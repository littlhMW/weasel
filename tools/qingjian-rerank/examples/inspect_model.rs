use qingjian_neural::CharScorer;
use std::path::Path;
use std::time::Instant;

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let model = std::env::args().nth(1).expect("model path");
    let scorer = CharScorer::load(Path::new(&model))?;
    println!("config: {:?}", scorer.model().config());
    let base = "今天的会议讨论了输入法候选排序和上下文选择的问题，大家认为本地模型应该优先保证稳定性与响应速度。";
    let keys = "shiyanshi";
    let candidates = ["实验室", "试验室", "十堰市", "实验式", "实验时"];
    for length in [0usize, 8, 16, 32, 48, 60, 64, 96, 128] {
        let context: String = base.chars().cycle().take(length).collect();
        let mut times = Vec::new();
        let mut last = Vec::new();
        for _ in 0..12 {
            let started = Instant::now();
            last = scorer.score_p2c_with_context(keys, &context, &candidates)?;
            times.push(started.elapsed().as_secs_f64() * 1000.0);
        }
        times.sort_by(|a, b| a.total_cmp(b));
        let mut order: Vec<usize> = (0..last.len()).collect();
        order.sort_by(|&a, &b| last[b].total_cmp(&last[a]));
        println!(
            "context_chars={length:3} median_ms={:6.1} max_ms={:6.1} scores={:?} order={:?}",
            times[times.len() / 2],
            times[times.len() - 1],
            last,
            order
        );
    }
    Ok(())
}
