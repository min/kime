# KimeText porting ledger

KimeText ports Texture's two text engines and the helpers around them.

The engines are split by directory, and no file is shared between them:

- **`Sources/KimeText/CoreText/`** is the CoreText engine (upstream TextExperiment, the engine behind
  `ASTextNode2`). It is Kime's default.
- **`Sources/KimeText/TextKit/`** is the legacy TextKit-1 engine (upstream TextKit, behind
  `ASTextNode`). `Sources/KimeText/Helpers/` (builder, TextKitAdditions, highlight overlay) goes
  with it.
- **`Sources/KimeText/Shared/`** holds the value types both engines use: `AttributedText` and
  `TextPath`. These are complete in the spec pass, and neither impl agent needs to edit them.

The deployment target is iOS 26 / tvOS 26 / macOS 26. Upstream's OS-version branches and deprecated
paths are dropped; see "Behaviour changes" below.

## Sources

| Upstream file | Swift file(s) | Status | Notes |
|---|---|---|---|
| TextExperiment/Component/ASTextLayout.h/.mm (ASTextContainer, ASTextLinePositionSimpleModifier) | CoreText/TextContainer.swift | ported | Value type. Clamping setters for size/insets/path are written. `hasSameLayoutParameters(as:)` is new and holds the cache's comparison. `NSCopying`/`NSSecureCoding`/the read-only flag are dropped, because value semantics replace them. Exclusion paths are `[TextPath]`. |
| TextExperiment/Component/ASTextLayout.h/.mm (ASTextLayout) | CoreText/TextLayout.swift, TextLayout+Query.swift, TextLayout+Drawing.swift | adapted | `final class TextLayout: Sendable`, immutable. Fallible initialisers replace the nil-returning factories. NSNotFound/sentinel returns become optionals. `drawInContext:…layer:` loses its `layer` parameter (CALayer attachment content is dropped). The `cancel` block becomes `isCancelled: (() -> Bool)?`, polled before each pass and between lines. The view-placing variant is `@MainActor`. NSCoding is dropped. `layouts(containers:)` flows the text through the containers, as upstream does. The per-thread framesetter cache is dropped. Drawing sets colours on the CGContext (no pushed UIKit context, except for debug numbers). See "Behaviour changes" for the layout deviations. |
| TextExperiment/Component/ASTextLine.h/.mm | CoreText/TextLine.swift | ported | `struct TextLine: Sendable`. CTLine is held in `CoreTextBox`. `position` is mutable for line-position modifiers. Attachment rects are stored relative to `position`, so they move with the line when a modifier moves it (upstream computed them once, before the modifier ran). |
| TextExperiment/Component/ASTextInput.h/.mm | CoreText/TextInput.swift | ported | `TextPosition`/`TextRange` are value types, not UITextPosition/UITextRange subclasses. The text node wraps them where UIKit needs those classes. |
| TextExperiment/Component/ASTextDebugOption.h/.mm | CoreText/TextDebugOption.swift | ported | Value type. The shared option is stored in a `Mutex`. Target registration is `@MainActor`, and `TextDebugTarget` is a `@MainActor` protocol. |
| TextExperiment/String/ASTextAttribute.h/.mm | CoreText/TextAttribute.swift | ported | Attribute value classes become `Sendable` structs. Attribute names keep upstream's raw values. `TextShadow.subShadow` is boxed. `TextAttachment.Content` is `.image`/`.view`; CALayer content is dropped. `TextHighlight` drops the tap/long-press blocks and `userInfo` (the node owns interaction). NSCoding/NSCopying are dropped. |
| TextExperiment/String/ASTextRunDelegate.h/.mm | CoreText/TextRunDelegate.swift | ported | A value struct plus `makeCTRunDelegate()`; `init?(_ CTRunDelegate)` reads it back. `userInfo` is dropped. The refCon is a retained box; live refCons are tracked under a `Mutex`, so `init?` returns nil for foreign delegates instead of misreading them. |
| TextExperiment/Utility/ASTextUtilities.h/.mm | CoreText/TextUtilities.swift | ported | Internal `enum TextUtilities`. Only the helpers the engine uses are kept; the general geometry and pixel helpers come from KimeCore pixel snapping. |
| TextExperiment/Utility/NSAttributedString+ASText.h/.mm | CoreText/AttributedString+Text.swift | adapted | The ~90 `as_` UIKit/paragraph property accessors are dropped, because Foundation's attribute API covers them. Kime-attribute access is typed through `TextAttributeKey<Value>`. The attachment-string factories, plain-text, discontinuous-attribute and highlight helpers are kept. The emoji attachment factory always uses image content: upstream used a UIImageView, which cannot be created off the main thread. Reading an attribute at `index == length` reads the last character, as upstream does. |
| TextExperiment/Utility/NSParagraphStyle+ASText.h/.mm | CoreText/ParagraphStyle+CoreText.swift | ported | `make(fromCTParagraphStyle:)` / `makeCTParagraphStyle()`. Line spacing uses `kCTParagraphStyleSpecifierLineSpacingAdjustment` instead of the deprecated `…LineSpacing`. |
| ASTextNode2.mm (ASTextNodeCompatibleLayoutWithContainerAndText and its cache) | CoreText/TextLayoutCache.swift | adapted | Moved here from the node so that it is testable and shareable. `package` access. It keeps 3 layouts per text and needs an exact size match plus `hasSameLayoutParameters`. NSCache is replaced by an LRU bounded by `entryLimit`. Failed layouts are not cached (upstream cached nil). |
| — | CoreText/CoreTextBox.swift | ported | A `@unchecked Sendable` box for immutable CF objects (unsafe proposal). |
| — | CoreText/TextLayout+Typesetter.swift | new | Performance (perf2-text). `PlainTypesetter`: a plain layout (rectangle, horizontal, system UI fonts, no paragraph setting but a uniform line spacing, left-to-right, no tabs or Unicode separators, only layout-neutral attributes) is built with `CTTypesetterSuggestLineBreak`/`CTTypesetterCreateLine`, with the line origins `CTFramesetterCreateFrame` gives (reproduced and checked: `PlainTypesetterTests`, and every plain layout in a debug build is asserted against the frame). With a row limit and end or no truncation it stops after the lines the layout uses. `FrameSource` creates `TextLayout.frame` (and its path) on first use for such layouts. Everything else uses the frame as before. |
| TextKit/ASTextKitContext.h/.mm | TextKit/TextKitContext.swift | ported | The stack is held in a `Mutex`. Access goes through `withLockedComponents { layoutManager, textStorage, textContainer in … }`, which takes a closure and returns a `Sendable` result. Creation takes a process-wide lock. No unsafe annotation: region-based isolation accepts handing the stack's members to the non-escaping body. The lock is not recursive, so code already inside it calls internal locked variants (truncater, positioning helpers). |
| TextKit/ASTextKitAttributes.h/.mm, ASTextNodeTypes.h | TextKit/TextKitAttributes.swift | ported | `Sendable, Hashable` struct. Attribute names keep upstream raw values. |
| TextKit/ASTextKitTruncating.h, ASTextKitTailTruncater.h/.mm | TextKit/TextKitTruncating.swift | ported | `firstVisibleRange` comes from a protocol extension and is `{0, 0}` when nothing is visible (upstream's tail truncater returned `{NSNotFound, 0}`, its renderer `{0, 0}`). Internal `truncate(layoutManager:textStorage:textContainer:)` runs inside a lock the renderer already holds. The context is held strongly (upstream: weak). |
| TextKit/ASTextKitFontSizeAdjuster.h/.mm | TextKit/TextKitFontSizeAdjuster.swift | ported | The cached scale factor is held in a `Mutex`. The sizing stack is built per measurement (upstream cached it lazily). `adjustFontSize` reads the runs from an immutable copy: upstream enumerated the string it was editing, so adjacent runs that became equal were coalesced and scaled twice (`fontsAreScaled`). |
| TextKit/ASTextKitShadower.h/.mm | TextKit/TextKitShadower.swift | ported | Value type; upstream's shared no-shadow singleton and padding cache are unnecessary. |
| TextKit/ASTextKitEntityAttribute.h/.mm | TextKit/TextKitEntityAttribute.swift | ported | `entity: any Hashable & Sendable`. |
| TextKit/ASTextKitCoreTextAdditions.h/.mm | TextKit/TextKitCoreTextAdditions.swift | ported | Free functions become static members of an enum. Two sets: upstream's set (which also lists keys shared with UIKit, such as paragraph and underline style) only decides whether a string is rebuilt; `isUnsupportedCoreTextAttribute` is the subset that is dropped (foreground color from context, run delegate, baseline class/info/reference info, underline color). Color values may be CGColor or UIColor. The deprecated `kCTParagraphStyleSpecifierLineSpacing` is no longer read; min/max line spacing and line spacing adjustment still map onto `lineSpacing`. |
| TextKit/ASTextNodeWordKerner.h/.mm | TextKit/TextNodeWordKerner.swift | ported | Stateless and `Sendable`. Only spaces that carry `.textNodeWordKerning` are changed; upstream changed every space and relied on the delegate being installed only for kerned text. The global per-font space-width cache (a map behind a dispatch queue) is dropped; the width is measured each time. |
| TextKit/ASLayoutManager.h/.mm | TextKit/TextKitLayoutManager.swift | ported | Internal. |
| TextKit/ASTextKitRenderer.h/.mm | TextKit/TextKitRenderer.swift | ported | Immutable `Sendable` class; sizing happens in `init`. The permanently disabled NSAttributedString fast path is dropped. Scaling, truncation and measuring happen in one locked call, and the scaled text storage never leaves it (upstream kept it in a `__block` variable across two lock sections). `lineCount` counts the line fragments of the glyphs laid out in the container (upstream walked all glyphs, including those past a line limit that have no fragment). |
| TextKit/ASTextKitRenderer+Positioning.h/.mm | TextKit/TextKitRenderer+Positioning.swift | ported | `enumerateTextIndexes(at:)` uses an `inout Bool` stop flag. `nearestTextIndex` returns an optional. `frame(for:)` returns external coordinates, as its doc says (upstream returned the internal rect), and `.null` for an out-of-range range instead of asserting. |
| TextKit/ASTextKitRenderer+TextChecking.h/.mm | TextKit/TextKitRenderer+TextChecking.swift | ported | The `ASTextKitTextCheckingResult` NSTextCheckingResult subclass is replaced by a value: `TextKitTextCheckingResult { kind: .entity / .truncation; range }`. An entity's range is the effective range of the entity attribute (upstream: the run of all-equal attributes). |
| TextKit/ASTextKitComponents.h/.mm | TextKit/TextKitComponents.swift | ported | The stack is held in a `Mutex`. `TextKitComponentsTextView` is written in full (thread-safe bounds, `isolated deinit` guard). `makeTextView(frame:)` is new: the text container cannot leave the lock, so the components create their own view; the container is handed over through `TextContainerHandoff` (unsafe proposal, `unsafe/KimeText-TextKit.proposed.txt`). Because the view is created with a TextKit-1 container it is a TextKit-1 text view from the start on iOS 26 (no compatibility-mode switch). Temporary sizing stacks copy the text under the lock first. Upstream's dealloc nil-ing of delegates is dropped (both are weak). |
| Details/ASMutableAttributedStringBuilder.h/.mm | Helpers/MutableAttributedStringBuilder.swift | ported | No longer an NSMutableAttributedString subclass; it is a plain final class (not `Sendable`). One pending transaction (range, add/set, attributes) as upstream; the string is created eagerly. `setAttributes` with an empty or `nil` dictionary clears the range (upstream silently dropped an empty pending set). |
| Details/NSMutableAttributedString+TextKitAdditions.h/.mm | Helpers/AttributedString+TextKitAdditions.swift | ported | |
| Details/ASHighlightOverlayLayer.h/.mm | Helpers/HighlightOverlayLayer.swift | ported | The `CALayer.as_allowsHighlightDrawing` associated-object category is replaced by the `HighlightOverlayHost` protocol. `defaultAction(forKey:)` returns `nil` (upstream `NSNull`; both end the action search, as the class method is its last step). The highlight color is a stored property copied by `init(layer:)` rather than a `@dynamic` default value. |

### Behaviour changes (decisions)

- **Line-position modifiers.** Kime assigns each line's `index` and `row` before it calls the
  modifier. Upstream called the modifier while every row was still 0, so
  `ASTextLinePositionSimpleModifier` stacked lines on row 0. The test
  `simpleLinePositionModifier` encodes the corrected behaviour.
- **Sentinels.** Sentinel return values (NSNotFound, nil-on-failure, `CGRectNull`) become optionals.
- **Attachments.** CALayer attachment content is not supported.
  - Text-highlight tap and long-press actions and `userInfo` are dropped.
  - The attachment-string factories drop `userInfo`.
- **iOS 26 cleanups.**
  - The iOS 10 height workaround in ASTextLayout (extend the frame height and measure beyond
    constraints) is **kept, without the OS gate**. On iOS 26, a frame of the exact container height
    gives the same lines (`exactHeightFrameShowsSameLines`), so line breaking no longer needs it.
    Truncation still does: the lines measured past the height are the "removed lines" that start
    and middle truncation take their text from (`heightLimitedStartTruncationUsesTextPastTheHeight`).
- **CoreText layout deviations** (TextLayout.swift).
  - Vertical form extends the measuring frame to the left (the direction columns progress) and
    tests "beyond constraint" with `minX`. Upstream extended it to the right, which pushed the first
    column outside the container (`verticalFormStaysInsideContainer`).
  - The truncation check compares against `NSMaxRange(range)` instead of the text length, so a
    subrange layout is not marked truncated just because text follows its range.
  - When even the first line lies past the constraint, the layout has no lines, `needsTruncation`
    is true and `visibleRange` is empty at `range.location`.
  - The row-count truncation takes the last line inside the constraint. Upstream took
    `lines[rowCount - 1]`, which assumes one line per row and dropped rows split by exclusion paths
    (`exclusionPathSplitsRows`).
  - Rows are clamped to be non-negative. `textBoundingRect` is computed after the line-position
    modifier runs.
  - Vertical rotate ranges: upstream shadowed a variable and so lost the previous range's mode;
    this port uses the intended mode.
  - The default truncation token uses `UIFont.systemFont(ofSize: 0.9 × size)` instead of
    re-creating the font by name.
  - `closestTextRange(at:)` keeps upstream's effective direction rule, in which the enum was
    compared with the RTL flag. `correctedRangeWithEdge` keeps upstream's check of the start's
    affinity for the end.
  - A strikethrough's shadows use the strikethrough's own style and position. Upstream used the
    underline's.
  - The deprecated `kCTCharacterShapeAttributeName` handling and pre-iOS-9 font fallbacks are
    dropped.
  - `UIGraphicsBeginImageContext` paths become `UIGraphicsImageRenderer`.
  - TextKit 1 is still used explicitly; `NSLayoutManager` is not deprecated.
- **Performance pass (perf-text).**
  - `TextLayoutCache` evicts the least recently used text in O(1) (a linked list through slot
    indices) instead of scanning every entry. The bound and order are unchanged.
  - Layout reuse. A cached layout also serves another container size when laying out again would
    give the same result (`TextLayout.reused(in:)`):
    - Allowed: the same width with any height that keeps the same lines inside the constraint, or
      a narrower width at which every line still fits.
    - Narrower widths are ruled out for: non-left alignments, right-to-left runs, negative tail
      indents, non-word-wrapping line breaks, hyphenation, truncated lines, paths, exclusion
      paths, vertical form, and line-position modifiers.
    - The returned layout carries the requested container. It shares the original CoreText frame,
      whose path keeps the original width.
    - Upstream required an equal size, so the draw at the measured bounds always laid the text out
      again.
    - `TextLayoutReuseTests` compares every reused layout of a varied corpus with a fresh layout.
  - A string without direct UTF-16 storage is copied before it goes to `CTFramesetter`. This covers
    an `NSAttributedString` made from a Swift `String` and 8-bit CF storage. CoreText reads a
    Swift-backed string about 10% slower in the layout benchmarks. Upstream copied every text before
    measuring anyway.

## Tests

### Upstream tests (24)

| Upstream test | Swift test | Status | Notes |
|---|---|---|---|
| ASTextKitTruncationTests.testEmptyTruncationStringSameAsStraightTextKitTailTruncation | TextKitTruncationTests.emptyTruncationStringSameAsStraightTextKitTailTruncation | ported | |
| ASTextKitTruncationTests.testSimpleTailTruncation | TextKitTruncationTests.simpleTailTruncation | ported | |
| ASTextKitTruncationTests.testAvoidedCharTailWordBoundaryTruncation | TextKitTruncationTests.avoidedCharTailWordBoundaryTruncation | ported | |
| ASTextKitTruncationTests.testAvoidedCharTailCharBoundaryTruncation | TextKitTruncationTests.avoidedCharTailCharBoundaryTruncation | ported | |
| ASTextKitTruncationTests.testHandleZeroSizeConstrainedSize | TextKitTruncationTests.handleZeroSizeConstrainedSize | ported | Upstream computed `NSEqualRanges(…firstVisibleRange)` without asserting it; it is now asserted. |
| ASTextKitTruncationTests.testHandleZeroHeightConstrainedSize | TextKitTruncationTests.handleZeroHeightConstrainedSize | ported | XCTAssertNoThrow becomes "completes without trapping". |
| ASTextKitTests.testSimpleStrings | TextKitTests.simpleStrings | adapted | FBSnapshotTestController is replaced by an in-test pixel comparison of the UITextView and renderer CGImages (device scale, zero tolerance; see Test changes). |
| ASTextKitTests.testChangingAPropertyChangesHash | TextKitTests.changingAPropertyChangesHash | ported | `hash()` becomes `hashValue`. |
| ASTextKitTests.testSameStringHashesSame | TextKitTests.sameStringHashesSame | ported | |
| ASTextKitTests.testStringsWithVariableAttributes | TextKitTests.stringsWithVariableAttributes | adapted | Pixel comparison, as for simpleStrings. |
| ASTextKitTests.testLinkInTextUsesForegroundColor | TextKitTests.linkInTextUsesForegroundColor | adapted | Pixel comparison, as for simpleStrings. |
| ASTextKitTests.testRectsForRangeBeyondTruncationSizeReturnsNonZeroNumberOfRects | TextKitTests.rectsForRangeBeyondTruncationSizeReturnsNonZeroNumberOfRects | ported | |
| ASTextKitTests.testTextKitComponentsCanCalculateSizeInBackground | TextKitTests.textKitComponentsCanCalculateSizeInBackground | adapted | The text view comes from `makeTextView(frame:)`. The background block becomes `Task.detached` awaited from the main actor, instead of an expectation with a 1 s timeout. Sanity checks are added on the sizes and `threadSafeBounds`. |
| ASTextNodeWordKernerTests.testSomeGlyphsToChangeIfWordKerning | TextNodeWordKernerTests.someGlyphsToChangeIfWordKerning | ported | Glyph and property buffers are zeroed; upstream passed uninitialised malloc buffers. |
| ASTextNodeWordKernerTests.testSpaceBoundingBoxForNoWordKerning | TextNodeWordKernerTests.spaceBoundingBoxForNoWordKerning | ported | |
| ASTextNodeWordKernerTests.testSpaceBoundingBoxForWordKerning | TextNodeWordKernerTests.spaceBoundingBoxForWordKerning | ported | |
| ASTextNodeWordKernerTests.testPerCharacterWordKerning | TextNodeWordKernerTests.perCharacterWordKerning | ported | |
| ASTextNodeWordKernerTests.testWordKerningDoesNotAlterGlyphOrigin | TextNodeWordKernerTests.wordKerningDoesNotAlterGlyphOrigin | ported | |
| ASMutableAttributedStringBuilderTests.testSimpleAttributions | MutableAttributedStringBuilderTests.simpleAttributions | adapted | A seeded SplitMix64 replaces unseeded `arc4random`, so failures reproduce. |
| ASMutableAttributedStringBuilderTests.testSetOverAdd | MutableAttributedStringBuilderTests.setOverAdd | ported | |
| ASTextKitCoreTextAdditionsTests.testAttributeCleansing | TextKitCoreTextAdditionsTests.attributeCleansing | ported | |
| ASTextKitCoreTextAdditionsTests.testNoAttributeCleansing | TextKitCoreTextAdditionsTests.noAttributeCleansing | ported | |
| ASTextKitCoreTextAdditionsTests.testNSParagraphStyleNoCleansing | TextKitCoreTextAdditionsTests.paragraphStyleNoCleansing | ported | |
| ASTextKitFontSizeAdjusterTests.testFontSizeAdjusterAttributes | TextKitFontSizeAdjusterTests.fontSizeAdjusterAttributes | ported | The upstream class is named ASFontSizeAdjusterTests. |

### New tests (161)

Each new test carries a `// new:` comment naming the upstream function it specifies. Expected
values are computed in the test from CoreText/UIKit (`Tests/KimeTextTests/TextTestSupport.swift`:
`Reference.lineMetrics`, `Reference.lineRanges` via CTFramesetter, `Bitmap` ink analysis).

| Suite | Count | Covers |
|---|---|---|
| TextLayoutTests | 44 | Creation failures; subranges; multiple containers and text flowing through them; the height workaround (exact-height frame vs. text past the height for start truncation); vertical form inside the container; single-line and multi-line sizing against CTLine/CTFramesetter; textBoundingRect vs textBoundingSize (alignment, insets); empty, whitespace-only and newline strings; maximumNumberOfRows; height truncation; start/middle/end truncation; the default token (0.9× system font, the text's colour) and a custom token; needsTruncation and visibleRange; exclusion paths (split rows, pushed lines); custom path containers; the simple and a custom line-position modifier; run delegates and attachments (rects, alignment to font); drawing-need flags; RTL and mixed-direction text; vertical form; identical concurrent layout on 16 tasks; concurrent queries on a shared layout. |
| TextLayoutQueryTests | 32 | Row/line lookups; point→line; closest line; affinity rules of `lineIndex(for: position)`; caret offsets and positions; every `closestPosition` rule (inside a line, at line edges, above/below, empty line, trailing linebreak, visible-range clamp, RTL); grabber positions; caret rect; `textRange(byExtending:)` (edges, emoji, composed sequences, CRLF, bindings, the four directions); `textRange(at:)` / `closestTextRange(at:)`; firstRect; selection rects for 1, 2 and 3 rows; `rect(for:)` as their union; edge-affinity correction. |
| TextLayoutDrawingTests (+ TextDebugOptionSharedTests) | 14 | Glyph transforms in the text and in a custom token; ink inside textBoundingRect and none outside; the point offset; cancellation; empty layout; truncated line; background border; underline; image attachment placement; view attachments added on the main actor and skipped off it; debug drawing; the shared debug option and its targets (serialized). |
| TextContainerTests | 8 | Defaults; size clipping; negative insets; path-derived size/insets; value semantics; layout-parameter comparison; TextPath. |
| TextInputTests | 3 | Position ordering by affinity; range normalisation; NSRange conversion. |
| TextAttributeTests | 24 | Attribute type classification and names; typed attributes round-trip; identity glyph transform; coalescing; backed-string plain text; discontinuous attributes; uniform attributes; canDrawWithUIKit; shadow conversion; sub-shadows; border factories; line style parts; highlights; the emoji attachment string; attachment equality; paragraph style round-trip; linebreak, emoji and content-mode utilities; AttributedText copying. |
| TextLayoutCacheTests | 8 | Hits on identical and equal input; misses on size or layout-parameter changes; 3 layouts per text; removeAll; failure; concurrent use. |
| PlainTypesetterTests | 4 | Typesetter-built layouts equal frame-built ones (600 generated texts in system fonts of every design and weight, several scripts, emoji, newlines, line spacings, decorations; 6 widths; row limits with end/start/middle/no truncation, height limits, insets): line ranges, origins, metrics, offsets, truncation, rows, bounds; the benchmark's measurement strings take the typesetter; settings it does not reproduce use the frame; the frame on demand. |
| TextKitTests (new part) | 7 | Renderer size vs a raw TextKit stack; isTruncated and lineCount; text checking for entities and the truncation token; shadower padding; renderer size including the shadow; entity equality; the default avoid set. |
| TextKitTruncationTests (new part) | 2 | Context stack configuration (tint only without a foreground colour, padding, limits); serialised concurrent locked access. |
| TextNodeWordKernerTests (new part) | 2 | No glyph changes without kerning; control-character actions. |
| MutableAttributedStringBuilderTests (new part) | 2 | Edits interleaved with attributes; remove after add. |
| TextKitCoreTextAdditionsTests (new part) | 3 | The unsupported-attribute list; attribute conversion; paragraph style from CoreText. |
| TextKitFontSizeAdjusterTests (new part) | 2 | Font scaling; scale-factor choice (also through the renderer). |
| TextKitAdditionsTests | 3 | Minimum, fixed and empty-range line heights. |
| HighlightOverlayLayerTests | 3 | Configuration; padded drawing that skips empty rects; `init(layer:)` copying. |

## Test changes

- `verticalFormStaysInsideContainer` uses Hiragino Sans at 17 points. The system font can select a mix of Korean and Chinese fallback fonts for the Japanese fixture, which changes column spacing with the simulator language. The string, container and assertions are unchanged.

- `TextLayoutTests.layoutsForSeveralContainers` (CoreText impl pass). The test expected the second
  layout's `visibleRange` to be the whole text. Upstream
  `+[ASTextLayout layoutWithContainers:text:range:]` flows the text instead: each layout starts at
  `range.location + visibleRange.length` of the previous one. The test now expects the second layout's
  range to be `{length, 0}` and its visible range to be empty. The new `layoutsFlowAcrossContainers`
  covers the flow itself.

### TextKit engine (impl pass)

- `TextKitTests` image helper (`simpleStrings`, `stringsWithVariableAttributes`,
  `linkInTextUsesForegroundColor`): both images are now rendered at the device scale
  (`UIGraphicsImageRendererFormat.preferred()`) instead of a fixed scale 2. Zero tolerance is kept.
  Evidence: `layer.render(in:)` composites the text view's backing store, which UIKit draws at the
  device scale (3 on the iPhone 17 simulator). At scale 2, "hello" in a 12 pt system font differed in
  380 pixels, all alpha-only at glyph edges (maximum delta 110), because the backing store was
  resampled; at scale 3 the images were identical. Upstream's snapshot tests also ran at the device
  scale.
- `TextKitTests.rendererTextChecking`: the truncation probe point now uses the line's mid-y
  (`entityRect.midY`) instead of `trailingRect.midY`. Upstream's `trailingRect` runs from the last
  glyph's line down to the bottom of the text container (100 pt here), so its mid-y (50) lies about
  30 pt below the single 20 pt line, outside the 44 pt touch grid plus 5 pt slop of
  `enumerateTextIndexes`; upstream's code returns no result there. The expected kind (`.truncation`)
  is unchanged.

## Open issues

- **Layer adoption.** Display and node layers should adopt `HighlightOverlayHost`; this is for
  KimeDisplay/KimeNodes. Until then, text nodes add overlays to their own layer.
- **TextLayout notes.**
  - The iOS 10 height workaround was checked and kept (see "Behaviour changes").
  - CoreText rounds the first baseline, so the first line's top can be about 0.4 pt above the
    container's top inset. The tests allow a 1 pt tolerance for this.
- **TextKit engine reference.** `TextKitTests.rendererTruncation` and
  `TextKitFontSizeAdjusterTests.scaleFactorChoice` pass against the upstream algorithms unchanged
  (truncation to 2 lines with "…"; the first fitting factor, 0.5, with fonts rounded to whole points).
- **TextKit components and UIKit.** After `makeTextView(frame:)` UIKit uses the stack on the main
  thread without the components' lock, exactly as upstream. Off-main sizing reads the text storage
  under the lock (a snapshot, or the shared stack when the view already has the requested width), so
  it must not overlap main-thread edits of the text view. EditableTextNode (KimeNodes) should size
  from the main thread or from its own copy of the text while editing.
- **TextKit scaled text.** As upstream, positioning queries (`rects`, `frame`, text checking) measure
  the unscaled, truncated text even when the renderer draws it scaled.
