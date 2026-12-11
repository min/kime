# Layout examples

Explore seven UIKit layouts, a reading-list screen and three Markdown screens in a single iOS app. Use the menu in the gallery’s navigation bar to choose **Manual** or **Builder**. Each example names its implementation beneath the title. The reading list labels its two cells **Manual** and **Macro**.

## Run in Xcode

Open `LayoutSpecExamples.xcodeproj`, select the **LayoutSpecExamples** scheme and an iOS 26 or later simulator, then run. The project uses the Kime and KimeMacros packages from this checkout. On the first build, Xcode resolves SwiftSyntax for the macro plug-in.

| Open in the gallery | What to look for |
| --- | --- |
| Post header | A flexible text column leaves room for the time label. |
| Photo caption | Padding pins a caption to the bottom of an image. |
| Photo badge | An absolutely positioned badge extends past the photo. |
| Flexible separators | The separators grow to fill space around centered text. |
| Corner badges | Three shapes of badge anchor to a photo. |
| User profile | A row combines a badged avatar with two shrinking text labels. |
| Grid layout | Fixed and flexible tracks align labels and swatches. One swatch spans two columns. |
| Reading list | Tap the second article to move it to the top. **Manual** opens `ManualArticleCellNode` and **Builder** opens `MacroArticleCellNode`. Both use `ArticleContent.body`. |
| Markdown: document | A long document with every element. Tap a link or an image to see the handlers, tick a task item, and use **Style** to switch to a custom `MarkdownStyle`. The chart is a ```` ```chart ```` code block that `blockNodeProvider` replaces. |
| Markdown: chat | A reply streams into the last cell of a `CollectionNode`. The list follows the bottom until you drag. Use the speedometer to change the speed (30–50 ms, 10–20 ms, every frame, or as fast as possible) and the arrow to restart. |
| Markdown: highlighter & math | A `log` highlighter chained in front of the built-in one, an alias, and a stand-in `MarkdownMathRenderer`. The menu turns each off. |

The first six layouts follow Texture’s `LayoutSpecExamples-Swift` sample. The grid demonstrates Kime’s column tracks and the reading list builds cells from a diffable table’s provider. [Hand-written layouts](LayoutSpecExamples/LayoutExampleNode+Layouts.swift) · [Builder layouts](LayoutSpecExamples/LayoutExampleNode+Builder.swift) · [Grid source](LayoutSpecExamples/GridLayoutSample.swift) · [Reading-list walkthrough](../../Docs/ReadingList.md)

## Launch a specific example

Set these arguments under **Product → Scheme → Edit Scheme → Run → Arguments**, or pass them to `simctl launch`.

| Argument | Effect |
| --- | --- |
| `-example <index>` | Opens the example at that zero-based index. Use `6` for the grid and `7` for the reading list. |
| `-syntax builder` | Selects **Builder**. Use `-syntax manual` for **Manual**, the default. |
| `-offline YES` | Uses local illustrations for network images. |
| `-example 8`, `9`, `10` | Opens the Markdown document, chat, and highlighter & math screens. |
| `-markdownStyle 1` | Starts the document screen in the custom reading style. |
| `-markdownMath NO` | Starts the highlighter screen without the math renderer. |
| `-markdownScroll <points>` | Scrolls the document or highlighter screen down that far after launch (for screenshots). |
| `-chatSpeed <0–3>` | Sets the chat speed: realistic, fast, every frame, or as fast as possible. |
| `-chatDiagnostics YES` | Prints late frames, cell heights behind their content, and frames in which the end of the reply was below the screen. |

The Markdown screens are described in the [Markdown guide](../../Docs/Markdown.md). The scheme runs in Release for now: in Debug, an inline image that loads after the document is on screen trips a thread-affinity assertion in KimeMarkdownUI.

The app installs one image loader at launch. It first tries Kime’s URLSession loader, then supplies a drawn placeholder if the fetch fails. Offline mode goes straight to the local image. [Sample image loader](LayoutSpecExamples/FallbackImageDownloader.swift) · [Gallery screenshots](Screenshots)

## Run from the command line

From the repository root, create a dedicated simulator, build the app, and open the macro version of the reading list.

```sh
export KIME_SIM=$(scripts/sim.sh create example)
xcodebuild -project Examples/LayoutSpecExamples/LayoutSpecExamples.xcodeproj \
  -scheme LayoutSpecExamples -destination "id=$KIME_SIM" \
  -derivedDataPath Examples/LayoutSpecExamples/.dd build
xcrun simctl bootstatus "$KIME_SIM" -b
xcrun simctl install "$KIME_SIM" \
  Examples/LayoutSpecExamples/.dd/Build/Products/Debug-iphonesimulator/LayoutSpecExamples.app
xcrun simctl launch "$KIME_SIM" org.kime.examples.LayoutSpecExamples \
  -example 7 -syntax builder -offline YES
```

When finished, run `scripts/sim.sh delete example` from the repository root. The Xcode project is checked in. After changing `project.yml` or adding source files, regenerate it with `xcodegen generate --spec Examples/LayoutSpecExamples/project.yml`.
