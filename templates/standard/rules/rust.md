---
description: Rust module layout (modern 2018+ without mod.rs), Clippy lint discipline, error/async safety, and colocated unit test rules
trigger: glob
paths:
  - "**/*.rs"
  - "**/Cargo.toml"
---

# Rust Coding Rules

- **Format & Lint**: Run `cargo fmt` (default `rustfmt` style) and `cargo clippy --all-targets -- -D warnings` on changed code. Don't silence lints (`#[allow(...)]`) by default — prefer refactoring unless there is a clear, documented reason.
- **Modern module layout (Rust 2018+)**: Never add or revive `foo/mod.rs`. Use `src/foo.rs` + `src/foo/*.rs` for directory modules (keeping `foo.rs` focused on `mod` / `pub use` facade) or a single `src/foo.rs` file.
- **Errors & async safety**: Avoid `unwrap()`/`expect()` in production code (tests are fine); propagate with `?` and add boundary context. Use `thiserror` in libraries and `anyhow` at app boundaries. Never hold locks across `.await` (extract data, drop guard, then await).
- **API & naming**: Follow Rust API Guidelines (`is_*`/`has_*`/`should_*` booleans, `///` docs on public items explaining what and why); keep diffs minimal and avoid unnecessary clones or dependencies.
- **Testing**: Keep unit tests colocated in the same `.rs` file (`#[cfg(test)] mod tests` at file bottom) and reserve `tests/` for integration/smoke flows; never widen private helpers to `pub`/`pub(crate)` solely for unit tests. Never weaken protected assertions or silence failing tests with `#[ignore]`; prefer the `test-driven-development` skill for new behavior.
