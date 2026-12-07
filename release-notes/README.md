# Release notes

One file per release tag. The file name must match the tag exactly:

```
release-notes/v2.5.0.md
release-notes/v2.5.0-FC1.md
release-notes/v0.1.1-c3.md
```

For upstream tags (`v2.5.0`) the body describes the upstream release. For fork
tags (`v2.5.0-FC1`) it describes the fork changes and, when relevant, the
upstream base they include.

The `Release` workflow reads `release-notes/<tag>.md`, appends the
`SHA256SUMS` block, and publishes it as the GitHub Release body. If the file is
missing, the workflow fails before building anything.

`tools/release.sh` also copies the notes to
`Github/release/<tag>/release-notes.md` for manual uploads.
