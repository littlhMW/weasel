//! Qingjian Hanzhang Tongbian scorer and local Weasel/Rime helper.
//!
//! Modes:
//!   qingjian-rerank <model> [request.json]   legacy one-shot / stdin mode
//!   qingjian-rerank serve <model> <dir> [qingjian-root]
//!                                           keep the models in a local server
//!
//! In serve mode the Rime filter exchanges request/response files in
//! `<dir>/spool`.  That avoids starting a process or reloading the model from
//! the Lua key path.  Requests are written to a temporary name and renamed to
//! `*.req`; the server replaces that suffix with `*.resp`.

use std::collections::BTreeMap;
use std::fs;
use std::io::{self, BufRead, BufWriter, Write};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use qingjian_neural::CharScorer;
use serde::{Deserialize, Serialize};

mod correction;

use correction::{CorrectionService, HintCandidate};

const MAX_REQUEST_BYTES: usize = 2 * 1024 * 1024;

#[derive(Deserialize)]
struct Request {
    /// Pinyin keys for the whole composition, without syllable separators.
    keys: String,
    /// Optional text before the cursor.
    #[serde(default)]
    context: String,
    candidates: Vec<String>,
    /// Opaque per-request identifier used only to attach accepted hints to
    /// their syllable pairs. No process or user identifiers are included.
    #[serde(default)]
    token: String,
    #[serde(default)]
    correct: bool,
}

#[derive(Serialize)]
struct Response {
    /// Tongbian's log P(candidate | pinyin, context); higher is better.
    scores: Vec<f64>,
    /// Candidate indexes sorted best-first.
    order: Vec<usize>,
    /// Candidates containing characters outside the model vocabulary. If this
    /// is non-empty, the batch is skipped, matching Qingjian's production path.
    unknown: Vec<usize>,
    /// "whole" puts every hint before original candidates; "edge" means the
    /// caller keeps the readable original first candidate in front.
    #[serde(skip_serializing_if = "Option::is_none")]
    hint_kind: Option<&'static str>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    hints: Vec<String>,
}

#[derive(Serialize)]
struct ErrorResponse {
    error: String,
}

fn evaluate(
    scorer: &CharScorer,
    request: &Request,
) -> Result<Response, Box<dyn std::error::Error>> {
    let texts: Vec<&str> = request.candidates.iter().map(String::as_str).collect();
    let unknown: Vec<usize> = texts
        .iter()
        .enumerate()
        .filter(|(_, text)| !scorer.vocab().knows(text))
        .map(|(index, _)| index)
        .collect();
    let (scores, order) = if unknown.is_empty() {
        let scores = if request.context.is_empty() {
            scorer.score_p2c(&request.keys, &texts)?
        } else {
            scorer.score_p2c_with_context(&request.keys, &request.context, &texts)?
        };
        let mut order: Vec<usize> = (0..scores.len()).collect();
        order.sort_by(|&a, &b| {
            scores[b]
                .partial_cmp(&scores[a])
                .unwrap_or(std::cmp::Ordering::Equal)
        });
        (scores, order)
    } else {
        (Vec::new(), Vec::new())
    };
    Ok(Response {
        scores,
        order,
        unknown,
        hint_kind: None,
        hints: Vec::new(),
    })
}

fn write_json_line<T: Serialize>(mut writer: impl Write, value: &T) -> io::Result<()> {
    serde_json::to_writer(&mut writer, value)?;
    writer.write_all(b"\n")?;
    writer.flush()
}

fn serve_impl(
    model: &Path,
    runtime_dir: &Path,
    qingjian_root: Option<&Path>,
) -> Result<(), Box<dyn std::error::Error>> {
    fs::create_dir_all(runtime_dir)?;
    let spool = runtime_dir.join("spool");
    fs::create_dir_all(&spool)?;
    let started = Instant::now();
    let scorer = CharScorer::load(model)?;
    let load_ms = started.elapsed().as_millis();
    let corrections = qingjian_root.and_then(|root| {
        let started = Instant::now();
        match CorrectionService::load(root, runtime_dir) {
            Ok(service) => {
                eprintln!(
                    "qingjian-rerank: Qingjian correction engine loaded in {} ms",
                    started.elapsed().as_millis()
                );
                Some(service)
            }
            Err(error) => {
                eprintln!("qingjian-rerank: correction disabled: {error}");
                None
            }
        }
    });
    let mut state = ServerState {
        corrections,
        pending: BTreeMap::new(),
    };

    let started_unix = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|duration| duration.as_secs())
        .unwrap_or(0);
    fs::write(
        runtime_dir.join("server.ready"),
        format!("pid={}\nstarted_unix={started_unix}\n", std::process::id()),
    )?;
    eprintln!(
        "qingjian-rerank: serving {} (model load {load_ms} ms)",
        spool.display()
    );

    let mut housekeeping = Instant::now();
    loop {
        let mut did_work = false;
        match fs::read_dir(&spool) {
            Ok(entries) => {
                for entry in entries.flatten() {
                    let path = entry.path();
                    if path.extension().and_then(|ext| ext.to_str()) != Some("req") {
                        if path.extension().and_then(|ext| ext.to_str()) == Some("fb") {
                            did_work = true;
                            if let Err(error) = handle_feedback(&mut state, &path) {
                                eprintln!(
                                    "qingjian-rerank: {}: {error}",
                                    path.file_name().unwrap_or_default().to_string_lossy()
                                );
                            }
                            let _ = fs::remove_file(&path);
                        }
                        continue;
                    }
                    did_work = true;
                    if let Err(error) = handle_spool_request(&scorer, &mut state, &path) {
                        eprintln!(
                            "qingjian-rerank: {}: {error}",
                            path.file_name().unwrap_or_default().to_string_lossy()
                        );
                        let _ = fs::remove_file(&path);
                    }
                }
            }
            Err(error) => {
                eprintln!("qingjian-rerank: cannot read spool: {error}");
                std::thread::sleep(Duration::from_millis(250));
                continue;
            }
        }
        if !did_work {
            std::thread::sleep(Duration::from_millis(1));
        }
        if housekeeping.elapsed() >= Duration::from_secs(5) {
            housekeeping = Instant::now();
            remove_old_responses(&spool);
        }
    }
}

struct ServerState {
    corrections: Option<CorrectionService>,
    pending: BTreeMap<String, Vec<HintCandidate>>,
}

#[derive(Deserialize)]
struct Feedback {
    action: String,
    token: String,
    /// One-based index of the hint in the response.
    index: usize,
}

fn handle_spool_request(
    scorer: &CharScorer,
    state: &mut ServerState,
    request_path: &Path,
) -> io::Result<()> {
    let source = fs::read(request_path)?;
    if source.len() > MAX_REQUEST_BYTES {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "request exceeds size limit",
        ));
    }
    let response = match serde_json::from_slice::<Request>(&source) {
        Ok(request) => match if request.candidates.len() >= 2 {
            evaluate(scorer, &request)
        } else {
            Ok(Response {
                scores: Vec::new(),
                order: Vec::new(),
                unknown: Vec::new(),
                hint_kind: None,
                hints: Vec::new(),
            })
        } {
            Ok(mut response) => {
                if request.correct {
                    if let Some(service) = state.corrections.as_mut() {
                        match service.hints(&request.keys) {
                            Ok(Some(hints)) => {
                                response.hint_kind =
                                    Some(if hints.whole { "whole" } else { "edge" });
                                response.hints = hints
                                    .candidates
                                    .iter()
                                    .map(|candidate| candidate.text.clone())
                                    .collect();
                                if !request.token.is_empty() {
                                    state
                                        .pending
                                        .insert(request.token.clone(), hints.candidates);
                                    while state.pending.len() > 128 {
                                        state.pending.pop_first();
                                    }
                                }
                            }
                            Ok(None) => {}
                            Err(error) => eprintln!(
                                "qingjian-rerank: correction query failed for {}: {error}",
                                request.keys.len()
                            ),
                        }
                    }
                }
                serde_json::to_string(&response)
            }
            Err(error) => serde_json::to_string(&ErrorResponse {
                error: error.to_string(),
            }),
        },
        Err(error) => serde_json::to_string(&ErrorResponse {
            error: format!("invalid request: {error}"),
        }),
    }
    .map_err(|error| io::Error::new(io::ErrorKind::InvalidData, error))?;

    // If the Rime side timed out, it removed the request. Do not leave a late
    // response behind in that case.
    if !request_path.exists() {
        return Ok(());
    }
    let response_path = request_path.with_extension("resp");
    let temporary_path = request_path.with_extension("resp.tmp");
    {
        let mut file = fs::File::create(&temporary_path)?;
        let mut writer = BufWriter::new(&mut file);
        writer.write_all(response.as_bytes())?;
        writer.write_all(b"\n")?;
        writer.flush()?;
    }
    let _ = fs::remove_file(&response_path);
    fs::rename(&temporary_path, &response_path)?;
    let _ = fs::remove_file(request_path);
    Ok(())
}

fn handle_feedback(state: &mut ServerState, path: &Path) -> Result<(), Box<dyn std::error::Error>> {
    let source = fs::read(path)?;
    let feedback: Feedback = serde_json::from_slice(&source)?;
    let pairs = state
        .pending
        .get(&feedback.token)
        .and_then(|hints| hints.get(feedback.index.wrapping_sub(1)))
        .ok_or("feedback references an unknown or expired hint")?
        .pairs
        .clone();
    let Some(service) = state.corrections.as_mut() else {
        return Ok(());
    };
    match feedback.action.as_str() {
        "accept" => service.accept(&pairs)?,
        "undo" => service.undo(&pairs)?,
        _ => return Err("unknown feedback action".into()),
    }
    Ok(())
}

fn remove_old_responses(spool: &Path) {
    let Ok(entries) = fs::read_dir(spool) else {
        return;
    };
    let now = SystemTime::now();
    for entry in entries.flatten() {
        let path = entry.path();
        let extension = path.extension().and_then(|ext| ext.to_str());
        if !matches!(extension, Some("resp" | "tmp")) {
            continue;
        }
        let old = entry
            .metadata()
            .and_then(|metadata| metadata.modified())
            .ok()
            .and_then(|modified| now.duration_since(modified).ok())
            .is_some_and(|age| age > Duration::from_secs(60));
        if old {
            let _ = fs::remove_file(path);
        }
    }
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if let Some("serve") = args.first().map(String::as_str) {
        let (model, runtime_dir, qingjian_root) = match args.as_slice() {
            [_, model, runtime_dir] => (model, runtime_dir, None),
            [_, model, runtime_dir, root] => (model, runtime_dir, Some(root)),
            _ => {
                eprintln!(
                    "usage: qingjian-rerank serve <hanzhang-tongbian.qjm> <runtime-dir> [qingjian-root]"
                );
                std::process::exit(2);
            }
        };
        if qingjian_root.is_none() {
            eprintln!("qingjian-rerank: no Qingjian root passed; spelling correction is disabled");
        }
        return serve_impl(
            Path::new(model),
            Path::new(runtime_dir),
            qingjian_root.map(Path::new),
        );
    }

    let mut args = args.into_iter();
    let Some(model) = args.next() else {
        eprintln!("usage: qingjian-rerank <hanzhang-tongbian.qjm>");
        eprintln!("read one JSON request per line from stdin");
        eprintln!("or: qingjian-rerank <model> <request.json>");
        eprintln!("or: qingjian-rerank serve <model> <runtime-dir> [qingjian-root]");
        std::process::exit(2);
    };

    let scorer = CharScorer::load(&PathBuf::from(model))?;
    if let Some(request_path) = args.next() {
        let source = fs::read_to_string(request_path)?;
        let request: Request = serde_json::from_str(source.trim_start_matches('\u{feff}'))?;
        let response = evaluate(&scorer, &request)?;
        let mut output = io::stdout().lock();
        write_json_line(&mut output, &response)?;
        return Ok(());
    }

    let stdin = io::stdin();
    let stdout = io::stdout();
    let mut output = io::BufWriter::new(stdout.lock());

    for line in stdin.lock().lines() {
        let line = line?;
        if line.trim().is_empty() {
            continue;
        }
        let request: Request = serde_json::from_str(&line)?;
        let response = evaluate(&scorer, &request)?;
        write_json_line(&mut output, &response)?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_request_with_optional_context() {
        let request: Request =
            serde_json::from_str(r#"{"keys":"nihao","candidates":["你好"]}"#).unwrap();
        assert_eq!(request.keys, "nihao");
        assert!(request.context.is_empty());
        assert_eq!(request.candidates, ["你好"]);
    }

    #[test]
    fn serializes_order_as_json() {
        let response = Response {
            scores: vec![-1.0, -2.0],
            order: vec![0, 1],
            unknown: vec![],
            hint_kind: None,
            hints: vec![],
        };
        let mut bytes = Vec::new();
        write_json_line(&mut bytes, &response).unwrap();
        assert_eq!(
            String::from_utf8(bytes).unwrap(),
            "{\"scores\":[-1.0,-2.0],\"order\":[0,1],\"unknown\":[]}\n"
        );
    }
}
