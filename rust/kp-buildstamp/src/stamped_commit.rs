fn stamped_commit(raw: &str) -> &str {
    let ok = (7..=64).contains(&raw.len())
        && raw
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b));
    if ok { raw } else { "unknown" }
}

#[cfg(test)]
mod tests {
    use super::stamped_commit;

    #[test]
    fn hex_ok() {
        assert_eq!(stamped_commit("abcdef0"), "abcdef0");
        assert_eq!(stamped_commit(&"a".repeat(64)), "a".repeat(64));
    }

    #[test]
    fn newline_is_unknown() {
        assert_eq!(stamped_commit("abcdef0\ncargo:rustc-env=EVIL=1"), "unknown");
    }

    #[test]
    fn empty_is_unknown() {
        assert_eq!(stamped_commit(""), "unknown");
    }

    #[test]
    fn strange_char_is_unknown() {
        assert_eq!(stamped_commit("abcdefg"), "unknown");
        assert_eq!(stamped_commit("ABCDEF0"), "unknown");
        assert_eq!(stamped_commit("abcde"), "unknown");
    }
}
