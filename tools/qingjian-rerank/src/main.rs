//! Prototype: load Qingjian's local Hanzhang Tongbian model outside Qingjian
//! and score a candidate list for a fixed pinyin input.
//!
//! This is an experiment. It is not wired into WeaselServer yet.

use std::io::{self, BufRead, Write};
use std::path::PathBuf;

use qingjian_neural::CharScorer;
use serde::{Deserialize, Serialize};

#[derive(Deserialize)]
struct Request {
    /// Pinyin keys for the whole composition, without syllable separators.
    keys: String,
    /// Optional text before the cursor.
    #[serde(default)]
    context: String,
    candidates: Vec<String>,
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
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let Some(model) = std::env::args_os().nth(1) else {
        eprintln!("usage: qingjian-rerank <hanzhang-tongbian.qjm>");
        eprintln!("read one JSON request per line from stdin");
        std::process::exit(2);
    };

    let scorer = CharScorer::load(&PathBuf::from(model))?;
    let stdin = io::stdin();
    let stdout = io::stdout();
    let mut output = io::BufWriter::new(stdout.lock());

    for line in stdin.lock().lines() {
        let line = line?;
        if line.trim().is_empty() {
            continue;
        }
        let request: Request = serde_json::from_str(&line)?;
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
        let response = Response {
            scores,
            order,
            unknown,
        };
        serde_json::to_writer(&mut output, &response)?;
        output.write_all(b"\n")?;
        output.flush()?;
    }
    Ok(())
}
