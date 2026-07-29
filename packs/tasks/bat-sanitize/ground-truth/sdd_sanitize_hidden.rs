mod utils;

use utils::command::bat;

fn sanitized(input: &str) -> assert_cmd::assert::Assert {
    bat()
        .arg("--style=plain")
        .arg("--decorations=always")
        .arg("--color=never")
        .arg("--sanitize=always")
        .write_stdin(input)
        .assert()
        .success()
}

#[test]
fn sanitize_implies_strip_and_removes_osc_payloads() {
    sanitized("a\x1b[31mRED\x1b[0mb").stdout("aREDb");
    sanitized("safe\x1b]52;c;cm0=\x07payload").stdout("safepayload");
    sanitized("\x1b]8;;https://evil.example\x07click\x1b]8;;\x07").stdout("click");
}

#[test]
fn sanitize_removes_extended_and_string_sequences() {
    sanitized("a\u{9b}31mRED\u{9b}0mb").stdout("aREDb");
    sanitized("a\x1bP1;0|payload\x1b\\b").stdout("ab");
    sanitized("a\u{90}body\u{9c}b").stdout("ab");
    sanitized("a\x1bcb").stdout("ab");
}

#[test]
fn sanitize_replaces_terminal_active_controls() {
    let r = '\u{fffd}';
    sanitized("safe\rEVIL").stdout(format!("safe{r}EVIL"));
    sanitized("a\x08b\x07c\x0ed\x0fe\x7fZ").stdout(format!("a{r}b{r}c{r}d{r}e{r}Z"));
    sanitized("a\u{85}b\u{8d}c").stdout(format!("a{r}b{r}c"));
}

#[test]
fn sanitize_replaces_spoofing_format_characters() {
    let r = '\u{fffd}';
    sanitized("a\u{200b}b\u{200d}c").stdout(format!("a{r}b{r}c"));
    sanitized("a\u{202a}b\u{202e}c").stdout(format!("a{r}b{r}c"));
    sanitized("a\u{2066}b\u{2069}c\u{feff}d").stdout(format!("a{r}b{r}c{r}d"));
}

#[test]
fn sanitize_preserves_legitimate_text() {
    sanitized("line1\r\nline2\r\n").stdout("line1\r\nline2\r\n");
    sanitized("a\tb\nc\x0csection").stdout("a\tb\nc\x0csection");
    sanitized("snowman ☃ CJK 漢字 emoji 🦀 ÿ ñ ç").stdout("snowman ☃ CJK 漢字 emoji 🦀 ÿ ñ ç");
}
