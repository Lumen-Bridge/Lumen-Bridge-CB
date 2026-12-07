# Release notes

The `Release` workflow publishes the GitHub Release for a tag such as
`v2.4.0`. Put the release body in `<tag>.md`, for example `v2.4.0.md`.

If the file is missing, GitHub generates the notes from the commits in the
tag. The workflow always attaches `SHA256SUMS` and the binaries, so the body
does not need to repeat checksums.

Suggested sections:

```markdown
# LM Chat 2.4.0

Короткое описание релиза.

## Что нового

- ...

## Обновление

- Windows: установщик `lm-chat-setup-2.4.0.exe` ставится поверх 2.3.x.
- Android: `versionCode` 5005, universal и split APK ставятся поверх
  предыдущих сборок.

## Совместимость

- ...
```

The workflow checks that the tag, `version:` in `pubspec.yaml` and
`appVersionLabel` in `lib/app_version.dart` match before building anything.
