extension Samples {
    static let html = ##"""
    <!DOCTYPE html>
    <html lang="en">
    <head>
      <meta charset="utf-8">
      <title>Kime &amp; Friends &#169; &#x1F600;</title>
      <!-- Styles
           spanning lines -->
      <style>
        body { margin: 0; font-family: -apple-system, sans-serif; }
        .card > h2:hover { color: #ff6600; }
      </style>
      <script type="module">
        import { start } from "./app.js";
        const count = 42; // answer
        if (count < 100 && count > 0) { start(`count: ${count}`); }
      </script>
      <script type="text/template"><p>{{ raw }}</p></script>
    </head>
    <body class="home dark" data-id=7 hidden>
      <h1 id="title">Hello, <em>world</em>!</h1>
      <img src="logo.png" alt="Logo &quot;K&quot;" width="64" />
      <a href="https://example.com/?a=1&amp;b=2"
         target='_blank'>Link</a>
      <p>Less than: 1 &lt; 2, unknown & raw</p>
      <svg viewBox="0 0 10 10"><path d="M0 0L10 10"/></svg>
      <![CDATA[ not markup <here> ]]>
      <input type="checkbox" checked>
      <br/>
      <ul>
        <li>One</li>
        <li>Two</li>
      </ul>
    </body>
    </html>
    """##

    static let xml = ##"""
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
        <!-- Bundle identity -->
        <key>CFBundleIdentifier</key>
        <string>com.example.kime</string>
        <key>CFBundleVersion</key>
        <integer>42</integer>
        <key>UIRequiresFullScreen</key>
        <true/>
        <key>Description</key>
        <string>Tom &amp; Jerry&apos;s &#8220;app&#8221;</string>
        <key>Scripts</key>
        <array>
            <string><![CDATA[if (a < b && c > d) { run(); }]]></string>
        </array>
        <ns:item xmlns:ns="urn:example" ns:kind='custom'>
            <ns:value unit="px">12.5</ns:value>
        </ns:item>
        <key>Colors</key>
        <array>
            <string>red</string>
            <string>green</string>
        </array>
        <key>Ratio</key>
        <real>0.75</real>
        <!--
            A multi-line comment
        -->
        <key>Empty</key>
        <string/>
    </dict>
    </plist>
    """##

    static let css = ##"""
    @charset "utf-8";
    @import url("theme.css") screen;

    /* Design tokens */
    :root {
      --accent: #0a84ff;
      --radius: 12px;
      --font: "SF Pro", system-ui, sans-serif;
    }

    html, body {
      margin: 0;
      padding: 0 1.5rem;
      font: 400 16px/1.4 var(--font);
    }

    .card > .title:hover,
    #main a[href^="https"]::after {
      color: rgba(10, 132, 255, .8);
      border: 1px solid var(--accent) !important;
      transition: opacity 200ms ease-in-out, transform .3s;
      background: url(data/bg.png) no-repeat;
      content: "\2192 next";
      width: calc(100% - 2 * var(--radius));
    }

    ul li:nth-child(2n + 1) { opacity: 0.5; }

    @media (max-width: 600px) and (prefers-color-scheme: dark) {
      .card {
        display: none;
        z-index: -1;
      }
    }

    @keyframes spin {
      from { transform: rotate(0deg); }
      to { transform: rotate(360deg); }
    }

    @font-face {
      font-family: "Kime";
      src: local("Kime"), url("kime.woff2") format("woff2");
    }
    """##

    static let scss = ##"""
    @use "sass:math";

    // Variables
    $primary: #333 !default;
    $sizes: (small: 8px, large: 24px);

    @mixin card($padding: 16px) {
      padding: $padding;
      border-radius: math.div($padding, 2);
    }

    %placeholder { color: red; }

    .nav {
      @include card(12px);
      background: lighten($primary, 10%);

      &__item {
        display: inline-block;

        &:hover { color: $primary; }
        &.is-active > a { font-weight: bold; }
      }

      @each $name, $size in $sizes {
        .icon-#{$name} { width: $size; }
      }

      @if $primary == #333 {
        border: none;
      } @else {
        border: 1px solid;
      }
    }

    /* block comment */
    .button {
      @extend %placeholder;
      margin-top: 4px;
    }
    """##

    static let markdown = ##"""
    # Kime Markdown

    A **bold** claim, an *emphasis*, some `inline code`, and ~~struck~~ text.
    Snake_case_words stay plain. Escaped \*stars\* too.

    ## Lists

    - First item with a [link](https://example.com "Title")
    - Second item with ![an image](img/logo.png)
      1. Nested ordered
      2) Another one
    - [ ] Task to do
    - [x] Done task

    > A quote with **strong** text
    > > Nested quote

    Setext Heading
    ==============

    ---

    | Column | Other |
    |:-------|------:|
    | `a`    | b     |

    ```swift
    let answer = 42 // comment
    print("value: \(answer)")
    ```

    ~~~
    plain fenced block
    ~~~

    <div align="center">HTML block</div>

    Autolink <https://kime.dev> and footnote[^1].

    [^1]: The footnote.
    [ref]: https://example.com/ref
    """##
}
