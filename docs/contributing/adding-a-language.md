# Adding or improving a language

All UI strings live in `Sources/TunePresenceL10n/`. English (`EnglishStrings.swift`) is the source of truth; every other language must contain exactly the same keys. A unit test (`LocalizationTests`) fails if a key is missing, empty, or has a mismatched `%@` placeholder, so you can't accidentally ship a half-translated language.

## Improve an existing language

1. Open the file for its region in `Sources/TunePresenceL10n/Translations/`:
   - `Translations+EastAsia.swift` — 日本語, 简体中文, 繁體中文, Tiếng Việt, ไทย, Bahasa Indonesia
   - `Translations+Europe.swift` — Español, Français, Deutsch, Português (Brasil), Italiano, Nederlands
   - `Translations+Other.swift` — Русский, Українська, Polski, Svenska, Türkçe, العربية, हिन्दी
   - `KoreanStrings.swift` — 한국어
2. Edit the string for the key you want to improve. Keep placeholders (`%@`, `{title}`, `{artist}`, …) exactly as they are, and leave brand names (Apple Music, Spotify, Tidal, YouTube Music, Discord, ImgBB, litterbox.catbox.moe) untranslated.
3. Run `swift test --filter LocalizationTests`.

A few keys worth knowing:

- `popover.playingOn`, `popover.openIn`, `settings.sources.listening`, `settings.sources.extensionConnected` each contain one `%@` — word order may change around it.
- `settings.customTemplate.footnote` must mention all six placeholders `{title}`, `{artist}`, `{album}`, `{albumArtist}`, `{year}`, `{device}` verbatim.
- `welcome.permission.deniedBody` names the macOS settings path; use the real localized names of System Settings for your language.

## Add a new language

1. **Register it** in `Sources/TunePresenceL10n/Localization.swift`:
   - add a case to `AppLanguage` with its BCP-47 code as raw value (for example `case catalan = "ca"`),
   - add its native name in `nativeName` (for example `"Català"`),
   - mark it right-to-left in `isRightToLeft` if needed.
2. **Create the table** — a new file `Sources/TunePresenceL10n/Translations/CatalanStrings.swift`:

   ```swift
   import Foundation

   enum CatalanStrings {
       static let strings: [String: String] = [
           "app.tagline": "…",
           // one entry per key in EnglishStrings.swift
       ]
   }
   ```

3. **Register the table** in `TranslationProviders.all` in `Localization.swift`:

   ```swift
   TranslationTable(code: "ca", strings: CatalanStrings.strings),
   ```

4. **Translate** every key from `EnglishStrings.swift`. Copying the English file and replacing values is the quickest start. Keep the same key order if you can — it makes diffs easy to review.
5. Run `swift test`. The parity tests tell you exactly which keys are missing or wrong.
6. Optional: check how it looks with `.build/debug/TunePresence --snapshot /tmp/shots locale-ca` (the code after `locale-` is the `AppLanguage` raw value).

`swift build` may warn about a non-exhaustive `switch` in `AppLanguage.nativeName` until step 1 is complete.

## Tips

- Keep strings short; they sit in narrow menu panels and settings rows.
- Match the tone of macOS in your language ("Settings", "Menu bar", "Now Playing" usually have official translations).
- Don't translate the `settings.section.*` titles in all caps — the UI applies styling itself.
- If a term has no natural translation, a short English word is better than an awkward literal one.
