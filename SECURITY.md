# Security

## Report a vulnerability

Use [GitHub private vulnerability reporting](https://github.com/minimal-labs/kime/security/advisories/new) when available. If the form is unavailable, open a public issue asking a maintainer to enable private reporting. Leave out all vulnerability details until a private channel is available.

Include the affected revision, OS and toolchain, a minimal reproduction using synthetic data, and the observed impact. Remove credentials, private documents, and identifying device information.

## Rendering content from outside your app

- Disable automatic images with `imagePolicy = .disabled` before supplying untrusted Markdown. HTTPS image requests can disclose that a document was viewed. See the [image policy guide](Docs/Markdown.md#images-and-links).
- Treat custom URL handlers, image loaders, request modifiers, and redirects as part of the app's trust boundary. Check destinations before opening or forwarding requests.
- The HTML renderer preserves raw markup. Sanitize its output before displaying untrusted content in a web view.
