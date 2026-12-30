//! Correction suggestions from Qingjian's own core.
//!
//! The helper does not reimplement pinyin correction. It asks a persistent
//! `qingjian_core::Engine`, loaded with Qingjian's read-only dictionaries,
//! for the candidates of the current keys. Candidates whose syllables use a
//! different (one-edit) syllable are surfaced as hints:
//!
//! * a whole-input correction is authoritative and goes to the front;
//! * a typo edge in an otherwise readable input is only an alternate and the
//!   caller must keep the original first candidate.
//!
//! Accepted hints feed the same `FrequencyLearner` typo table that the core
//! reads on subsequent queries. Its frequency arithmetic is covered by the
//! upstream tests (90-day half-life, 365-day cold removal).

use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;

use qingjian_core::dictionary::{Dictionary, WordList};
use qingjian_core::{CandidateKind, Engine};
use qingjian_learning::FrequencyLearner;

#[derive(Debug, Clone)]
pub struct HintCandidate {
    pub text: String,
    pub pairs: Vec<(String, String)>,
    /// One-based position in Qingjian's candidate list.
    pub rank: usize,
}

#[derive(Debug, Clone)]
pub struct Hints {
    /// True for a correction selected by the core for an input that does not
    /// read as typed. False for a typo edge competing with readable input.
    pub whole: bool,
    pub candidates: Vec<HintCandidate>,
}

pub struct CorrectionService {
    engine: Engine,
    qingjian_root: PathBuf,
    runtime_dir: PathBuf,
    learning_stamp: String,
}

impl CorrectionService {
    /// `qingjian_root` is the installed Qingjian application directory, which
    /// contains `data/generated/dict.qj` and `english.qj`. The learning file
    /// lives in our own runtime directory and is never Qingjian's user data.
    pub fn load(
        qingjian_root: &Path,
        runtime_dir: &Path,
    ) -> Result<Self, Box<dyn std::error::Error>> {
        let (engine, learning_stamp) = Self::build_engine(qingjian_root, runtime_dir)?;
        Ok(Self {
            engine,
            qingjian_root: qingjian_root.to_path_buf(),
            runtime_dir: runtime_dir.to_path_buf(),
            learning_stamp,
        })
    }

    fn build_engine(
        qingjian_root: &Path,
        runtime_dir: &Path,
    ) -> Result<(Engine, String), Box<dyn std::error::Error>> {
        let dictionary_path = qingjian_root.join("data/generated/dict.qj");
        let english_path = qingjian_root.join("data/generated/english.qj");
        let learning_dir = runtime_dir.join("learning");
        std::fs::create_dir_all(&learning_dir)?;
        let learning_path = learning_dir.join("user.tsv");
        let dictionary = Dictionary::from_path(&dictionary_path)?;
        let learner = FrequencyLearner::from_path(&learning_path)?;
        let mut engine = Engine::new(dictionary).with_learner(Box::new(learner));

        // Qingjian skips correction for an input that is exactly an English
        // word only when its English list is present. Load it when available.
        if english_path.is_file() {
            match WordList::from_path(&english_path) {
                Ok(english) => engine = engine.with_english(english),
                Err(error) => eprintln!("qingjian-rerank: no English word list: {error}"),
            }
        }
        engine.set_spelling_correction(true);
        let stamp = learning_stamp(&learning_dir);
        Ok((engine, stamp))
    }

    /// The user may edit the plain-text habit tables while the helper runs.
    /// Reload when their metadata changes; a failed reload keeps the old
    /// in-memory engine so typing is never interrupted.
    fn reload_if_changed(&mut self) {
        let learning_dir = self.runtime_dir.join("learning");
        if learning_stamp(&learning_dir) == self.learning_stamp {
            return;
        }
        match Self::build_engine(&self.qingjian_root, &self.runtime_dir) {
            Ok((engine, stamp)) => {
                self.engine = engine;
                self.learning_stamp = stamp;
                eprintln!("qingjian-rerank: reloaded edited habit tables");
            }
            Err(error) => eprintln!("qingjian-rerank: edited habit tables not loaded: {error}"),
        }
    }

    fn refresh_stamp(&mut self) {
        self.learning_stamp = learning_stamp(&self.runtime_dir.join("learning"));
    }

    fn hint_for_candidate(
        &self,
        query: &qingjian_core::Query,
        candidate: &qingjian_core::Candidate,
    ) -> Option<HintCandidate> {
        let raw_syllables: Vec<String> = query
            .segmentations
            .first()?
            .syllables
            .iter()
            .map(|syllable| syllable.text.clone())
            .collect();

        let pairs: Vec<(String, String)> = if let Some(correction) = query.correction.as_ref() {
            let consumed: usize = candidate.syllables.iter().map(String::len).sum();
            correction
                .typo_pair(consumed)
                .into_iter()
                .collect::<Vec<_>>()
        } else {
            // A word-graph typo edge changes exactly one complete syllable of
            // the readable input. Different segmentations (xian'zai vs
            // xi'an'zai), fuzzy initials and abbreviations are not typos.
            if raw_syllables.len() != candidate.syllables.len() || candidate.syllables.len() < 2 {
                return None;
            }
            let mut changed = Vec::new();
            for (typed, intended) in raw_syllables.iter().zip(candidate.syllables.iter()) {
                if typed == intended {
                    continue;
                }
                qingjian_core::correction::typo::kind(typed, intended)?;
                changed.push((typed.clone(), intended.clone()));
            }
            if changed.len() != 1 {
                return None;
            }
            changed
        };

        if pairs.is_empty() {
            return None;
        }
        Some(HintCandidate {
            text: candidate.text.clone(),
            pairs,
            rank: 0,
        })
    }

    /// Return at most three whole-input corrections or two typo-edge hints.
    /// The caller answers for ordering and for not letting an edge displace a
    /// readable original first candidate.
    pub fn hints(&mut self, keys: &str) -> Result<Option<Hints>, Box<dyn std::error::Error>> {
        self.reload_if_changed();
        if keys.len() < 4 || keys.len() > 24 || !keys.bytes().all(|b| b.is_ascii_lowercase()) {
            return Ok(None);
        }
        self.engine.set_input(keys);
        let query = self.engine.query()?;
        let whole = query.correction.is_some();
        let limit = if whole { 3 } else { 2 };
        let mut candidates = Vec::new();
        for (rank, candidate) in query.candidates.items.iter().enumerate() {
            if candidates.len() >= limit {
                break;
            }
            if !whole && rank >= 2 {
                // An edge that is not already near the top is a weak what-if,
                // not a correction worth showing beside a readable input.
                break;
            }
            if !matches!(
                candidate.kind,
                CandidateKind::Chinese | CandidateKind::Sentence
            ) {
                continue;
            }
            if candidates
                .iter()
                .any(|existing: &HintCandidate| existing.text == candidate.text)
            {
                continue;
            }
            if let Some(mut hint) = self.hint_for_candidate(&query, candidate) {
                hint.rank = rank + 1;
                candidates.push(hint);
            }
        }
        if candidates.is_empty() {
            return Ok(None);
        }
        Ok(Some(Hints { whole, candidates }))
    }

    /// Record corrections the user actually accepted. `pairs` came from this
    /// service's hint response, not from text typed back over IPC.
    pub fn accept(&mut self, pairs: &[(String, String)]) -> Result<(), Box<dyn std::error::Error>> {
        if pairs.is_empty() {
            return Ok(());
        }
        for (typed, intended) in pairs {
            self.engine.learner_mut().record_typo(typed, intended);
        }
        self.engine.learner_mut().flush();
        self.refresh_stamp();
        Ok(())
    }

    /// Undo one accepted correction (one pair per accepted hint in practice).
    pub fn undo(&mut self, pairs: &[(String, String)]) -> Result<(), Box<dyn std::error::Error>> {
        if pairs.is_empty() {
            return Ok(());
        }
        for (typed, intended) in pairs {
            self.engine.learner_mut().unrecord_typo(typed, intended);
        }
        self.engine.learner_mut().flush();
        self.refresh_stamp();
        Ok(())
    }
}

fn learning_stamp(directory: &Path) -> String {
    let Ok(entries) = std::fs::read_dir(directory) else {
        return String::new();
    };
    let mut parts = Vec::new();
    for entry in entries.flatten() {
        let Ok(metadata) = entry.metadata() else {
            continue;
        };
        if !metadata.is_file() {
            continue;
        }
        let modified = metadata
            .modified()
            .ok()
            .and_then(|time| time.duration_since(UNIX_EPOCH).ok())
            .map(|duration| duration.as_nanos())
            .unwrap_or(0);
        parts.push(format!(
            "{}:{}:{}",
            entry.file_name().to_string_lossy(),
            metadata.len(),
            modified
        ));
    }
    parts.sort();
    parts.join("|")
}

#[cfg(test)]
mod tests {
    use super::*;
    use qingjian_core::dictionary::Dictionary;

    fn service(dictionary: &str) -> CorrectionService {
        let dictionary = Dictionary::parse(dictionary).unwrap();
        let engine = Engine::new(dictionary).with_learner(Box::new(FrequencyLearner::default()));
        CorrectionService {
            engine,
            qingjian_root: PathBuf::new(),
            runtime_dir: std::env::temp_dir().join("qj-rerank-no-external-tables"),
            learning_stamp: String::new(),
        }
    }

    fn pair(typed: &str, intended: &str) -> (String, String) {
        (typed.to_owned(), intended.to_owned())
    }

    #[test]
    fn whole_correction_records_and_undoes_the_syllable_pair() {
        let mut service = service(
            "你好吗\tni hao ma\t5000\n你好\tni hao\t9000\n你\tni\t90000\n好\thao\t80000\n吗\tma\t70000\n",
        );
        let hints = service.hints("nihooma").unwrap().unwrap();
        assert!(hints.whole);
        assert_eq!(hints.candidates[0].text, "你好吗");
        assert_eq!(hints.candidates[0].pairs, vec![pair("hoo", "hao")]);

        service.accept(&hints.candidates[0].pairs).unwrap();
        assert_eq!(service.engine.learner().typo_count("hoo", "hao"), 1);
        service.undo(&hints.candidates[0].pairs).unwrap();
        assert_eq!(service.engine.learner().typo_count("hoo", "hao"), 0);
    }

    #[test]
    fn readable_input_does_not_get_a_whole_correction() {
        let mut service = service(
            "没关系\tmei guan xi\t800000\n关系\tguan xi\t500000\n没\tmei\t900000\n干\tgan\t200000\n\
             洗\txi\t100000\n美感\tmei gan\t300000\n感谢\tgan xie\t300000\n谢\txie\t50000\n",
        );
        let hints = service.hints("meiganxi").unwrap().unwrap();
        assert!(
            !hints.whole,
            "a readable input must not become a whole correction"
        );
        let hint = hints
            .candidates
            .iter()
            .find(|hint| hint.text == "没关系")
            .unwrap();
        assert_eq!(hint.pairs, vec![pair("gan", "guan")]);

        // A genuinely readable alternative with no typo edge near the top is
        // left alone; only candidates from the first two positions can be
        // surfaced as optional edge hints.
        assert!(service.hints("meiganxie").unwrap().is_none());
    }

    #[test]
    fn input_length_and_alphabet_guards_hold() {
        let mut service = service("你好\tni hao\t10\n");
        assert!(service.hints("nih").unwrap().is_none());
        assert!(service.hints("niHao").unwrap().is_none());
        assert!(service.hints("ni'hao").unwrap().is_none());
    }

    #[test]
    fn semantic_choice_between_same_syllables_is_not_a_correction() {
        // The model may prefer 你好世界 over 你好师姐, but both consume the
        // same typed syllables. That is reranking, not a spelling correction.
        let mut service =
            service("你好世界\tni hao shi jie\t9000\n你好师姐\tni hao shi jie\t8000\n");
        assert!(service.hints("nihaoshijie").unwrap().is_none());
    }
}
