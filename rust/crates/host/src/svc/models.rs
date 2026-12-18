//! Which model each folder's newest agent session uses, for `work.feed`: read
//! from the agents' own transcripts under `home`. Never fails: whatever cannot
//! be read or parsed is left out.

use std::collections::HashMap;
use std::fs::{self, File};
use std::io::{BufRead, BufReader, Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, SystemTime};

use serde_json::{json, Map, Value};

/// A transcript older than this tells nothing about what is in use now.
const MAX_AGE: Duration = Duration::from_secs(48 * 3600);
/// How much of a Claude transcript's end is searched for its newest model.
const CLAUDE_TAIL: u64 = 600_000;
/// Claude transcripts looked at per project folder, newest first.
const CLAUDE_FILES: usize = 3;
/// Codex sessions looked at, newest by path (they are dated folders).
const CODEX_FILES: usize = 40;

/// What one transcript said: (folder, model) pairs, empty when nothing usable.
type Parsed = Vec<(String, String)>;
type Cache = HashMap<PathBuf, (SystemTime, u64, Parsed)>;

fn cache() -> &'static Mutex<Cache> {
    static CACHE: OnceLock<Mutex<Cache>> = OnceLock::new();
    CACHE.get_or_init(Mutex::default)
}

/// `{"claude": {cwd: model}, "codex": {cwd: model}, "cursor": model | null}`.
pub fn models(home: &Path) -> Value {
    models_at(home, SystemTime::now())
}

fn models_at(home: &Path, now: SystemTime) -> Value {
    let mut seen = Vec::new();
    let claude = claude(home, now, &mut seen);
    let codex = codex(home, now, &mut seen);
    if let Ok(mut c) = cache().lock() {
        // shortcut: parallel feeds for other homes (tests) evict each other, costing only a re-read.
        c.retain(|p, _| seen.contains(p));
    }
    json!({"claude": claude, "codex": codex, "cursor": cursor(home)})
}

fn fresh(mtime: SystemTime, now: SystemTime) -> bool {
    now.duration_since(mtime).map_or(true, |age| age <= MAX_AGE)
}

/// Sets `out[cwd] = model` when `mtime` beats what is there.
fn put(
    out: &mut Map<String, Value>,
    best: &mut HashMap<String, SystemTime>,
    parsed: &Parsed,
    mtime: SystemTime,
) {
    for (cwd, model) in parsed {
        if best.get(cwd).is_none_or(|b| mtime > *b) {
            best.insert(cwd.clone(), mtime);
            out.insert(cwd.clone(), json!(model));
        }
    }
}

/// The transcript's parse, from the cache when its (mtime, length) are unchanged.
fn cached(
    path: &Path,
    mtime: SystemTime,
    len: u64,
    seen: &mut Vec<PathBuf>,
    parse: impl FnOnce() -> Parsed,
) -> Parsed {
    seen.push(path.to_path_buf());
    if let Ok(c) = cache().lock() {
        if let Some((m, l, p)) = c.get(path) {
            if *m == mtime && *l == len {
                return p.clone();
            }
        }
    }
    let parsed = parse();
    if let Ok(mut c) = cache().lock() {
        c.insert(path.to_path_buf(), (mtime, len, parsed.clone()));
    }
    parsed
}

/// `(path, mtime, len)` of every `*.jsonl` directly in `dir`.
fn jsonl(dir: &Path) -> Vec<(PathBuf, SystemTime, u64)> {
    let Ok(rd) = fs::read_dir(dir) else {
        return Vec::new();
    };
    rd.flatten()
        .filter(|e| e.path().extension().is_some_and(|x| x == "jsonl"))
        .filter_map(|e| {
            let m = e.metadata().ok()?;
            Some((e.path(), m.modified().ok()?, m.len()))
        })
        .collect()
}

fn claude(home: &Path, now: SystemTime, seen: &mut Vec<PathBuf>) -> Map<String, Value> {
    let mut out = Map::new();
    let mut best = HashMap::new();
    let Ok(dirs) = fs::read_dir(home.join(".claude/projects")) else {
        return out;
    };
    for dir in dirs.flatten() {
        let mut files = jsonl(&dir.path());
        files.sort_by_key(|f| std::cmp::Reverse(f.1));
        for (path, mtime, len) in files.into_iter().take(CLAUDE_FILES) {
            if !fresh(mtime, now) {
                break;
            }
            let parsed = cached(&path, mtime, len, seen, || parse_claude(&path, len));
            if !parsed.is_empty() {
                put(&mut out, &mut best, &parsed, mtime);
                break;
            }
        }
    }
    out
}

fn parse_claude(path: &Path, len: u64) -> Parsed {
    let Ok(mut f) = File::open(path) else {
        return Vec::new();
    };
    let mut buf = Vec::new();
    if f.seek(SeekFrom::Start(len.saturating_sub(CLAUDE_TAIL)))
        .is_err()
        || f.read_to_end(&mut buf).is_err()
    {
        return Vec::new();
    }
    let text = String::from_utf8_lossy(&buf);
    let (mut cwd, mut model) = (None, None);
    for l in text.lines().rev() {
        if model.is_none() && l.contains("\"model\":\"claude") && l.contains("\"assistant\"") {
            model = field(l, |v| v["message"]["model"].as_str().map(str::to_owned));
        }
        if cwd.is_none() && l.contains("\"cwd\":\"") {
            cwd = field(l, |v| v["cwd"].as_str().map(str::to_owned));
        }
        if cwd.is_some() && model.is_some() {
            break;
        }
    }
    let (Some(cwd), Some(model)) = (cwd, model) else {
        return Vec::new();
    };
    let first = File::open(path).ok().and_then(|f| {
        let mut r = BufReader::new(f);
        let mut line = Vec::new();
        loop {
            line.clear();
            if r.read_until(b'\n', &mut line).ok()? == 0 {
                return None;
            }
            let l = String::from_utf8_lossy(&line);
            if l.contains("\"cwd\":\"") {
                if let Some(c) = field(&l, |v| v["cwd"].as_str().map(str::to_owned)) {
                    return Some(c);
                }
            }
        }
    });
    let mut parsed = vec![(cwd.clone(), model.clone())];
    if let Some(c0) = first.filter(|c| *c != cwd) {
        parsed.push((c0, model));
    }
    parsed
}

fn field(line: &str, get: impl FnOnce(&Value) -> Option<String>) -> Option<String> {
    get(&serde_json::from_str::<Value>(line).ok()?)
}

fn codex(home: &Path, now: SystemTime, seen: &mut Vec<PathBuf>) -> Map<String, Value> {
    let mut out = Map::new();
    let mut best = HashMap::new();
    let mut paths = Vec::new();
    for y in subdirs(&home.join(".codex/sessions")) {
        for m in subdirs(&y) {
            for d in subdirs(&m) {
                paths.extend(jsonl(&d));
            }
        }
    }
    paths.sort_by(|a, b| a.0.cmp(&b.0));
    for (path, mtime, len) in paths.into_iter().rev().take(CODEX_FILES).rev() {
        if !fresh(mtime, now) {
            continue;
        }
        let parsed = cached(&path, mtime, len, seen, || parse_codex(&path));
        put(&mut out, &mut best, &parsed, mtime);
    }
    out
}

fn subdirs(dir: &Path) -> Vec<PathBuf> {
    fs::read_dir(dir)
        .map(|rd| {
            rd.flatten()
                .map(|e| e.path())
                .filter(|p| p.is_dir())
                .collect()
        })
        .unwrap_or_default()
}

fn parse_codex(path: &Path) -> Parsed {
    let Ok(f) = File::open(path) else {
        return Vec::new();
    };
    let mut r = BufReader::new(f);
    let (mut cwd, mut model) = (None, None);
    let mut line = Vec::new();
    loop {
        line.clear();
        if !matches!(r.read_until(b'\n', &mut line), Ok(n) if n > 0) {
            break;
        }
        let l = String::from_utf8_lossy(&line);
        if cwd.is_none() && l.contains("\"session_meta\"") {
            if let Ok(v) = serde_json::from_str::<Value>(&l) {
                if v["payload"]["thread_source"] == "subagent" {
                    return Vec::new();
                }
                cwd = v["payload"]["cwd"].as_str().map(str::to_owned);
            }
        }
        if l.contains("\"turn_context\"") {
            if let Some(m) = field(&l, |v| {
                v["payload"]["model"]
                    .as_str()
                    .filter(|m| !m.is_empty())
                    .map(str::to_owned)
            }) {
                model = Some(m);
            }
        }
    }
    cwd.zip(model).into_iter().collect()
}

fn cursor(home: &Path) -> Value {
    fs::read(home.join(".cursor/cli-config.json"))
        .ok()
        .and_then(|b| serde_json::from_slice::<Value>(&b).ok())
        .and_then(|v| v["model"]["modelId"].as_str().map(|m| json!(m)))
        .unwrap_or(Value::Null)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn write(home: &Path, rel: &str, body: &str) -> PathBuf {
        let p = home.join(rel);
        fs::create_dir_all(p.parent().expect("parent")).expect("mkdir");
        fs::write(&p, body).expect("write");
        p
    }

    fn age(p: &Path, by: Duration) {
        let t = SystemTime::now() - by;
        File::options()
            .write(true)
            .open(p)
            .expect("open")
            .set_modified(t)
            .expect("mtime");
    }

    fn claude_file(cwd: &str, model: &str) -> String {
        format!(
            "{{\"cwd\":\"/first\",\"type\":\"user\"}}\nnot json \"cwd\":\"\n{{\"cwd\":\"{cwd}\",\"type\":\"assistant\",\"message\":{{\"model\":\"{model}\"}}}}\n"
        )
    }

    #[test]
    fn claude_newest_file_with_both_maps_current_and_first_cwd() {
        let home = tempfile::tempdir().expect("home");
        let old = write(
            home.path(),
            ".claude/projects/p/a.jsonl",
            &claude_file("/old", "claude-old"),
        );
        age(&old, Duration::from_secs(3600));
        write(
            home.path(),
            ".claude/projects/p/b.jsonl",
            &claude_file("/new", "claude-new"),
        );
        let out = models(home.path());
        assert_eq!(
            out["claude"],
            json!({"/new": "claude-new", "/first": "claude-new"})
        );
        assert_eq!(out["codex"], json!({}));
        assert_eq!(out["cursor"], Value::Null);
    }

    #[test]
    fn a_file_older_than_48h_is_ignored() {
        let home = tempfile::tempdir().expect("home");
        let p = write(
            home.path(),
            ".claude/projects/p/a.jsonl",
            &claude_file("/x", "claude-x"),
        );
        age(&p, Duration::from_secs(49 * 3600));
        assert_eq!(models(home.path())["claude"], json!({}));
    }

    #[test]
    fn codex_skips_subagents_and_the_last_turn_context_wins() {
        let home = tempfile::tempdir().expect("home");
        let main = "{\"type\":\"session_meta\",\"payload\":{\"cwd\":\"/w\"}}\ngarbage\n{\"type\":\"turn_context\",\"payload\":{\"model\":\"gpt-a\"}}\n{\"type\":\"turn_context\",\"payload\":{\"model\":\"gpt-b\"}}\n";
        let sub = "{\"type\":\"session_meta\",\"payload\":{\"cwd\":\"/s\",\"thread_source\":\"subagent\"}}\n{\"type\":\"turn_context\",\"payload\":{\"model\":\"gpt-s\"}}\n";
        write(home.path(), ".codex/sessions/2026/12/18/a.jsonl", main);
        write(home.path(), ".codex/sessions/2026/12/18/b.jsonl", sub);
        assert_eq!(models(home.path())["codex"], json!({"/w": "gpt-b"}));
    }

    #[test]
    fn cursor_model_is_read() {
        let home = tempfile::tempdir().expect("home");
        write(
            home.path(),
            ".cursor/cli-config.json",
            "{\"model\":{\"modelId\":\"composer-2\"}}",
        );
        assert_eq!(models(home.path())["cursor"], json!("composer-2"));
    }

    #[test]
    fn a_changed_transcript_is_read_again() {
        let home = tempfile::tempdir().expect("home");
        let p = write(
            home.path(),
            ".claude/projects/p/a.jsonl",
            &claude_file("/x", "claude-1"),
        );
        assert_eq!(models(home.path())["claude"]["/x"], json!("claude-1"));
        fs::write(&p, claude_file("/x", "claude-22")).expect("rewrite");
        assert_eq!(models(home.path())["claude"]["/x"], json!("claude-22"));
    }
}
