# Aberrant third-party licenses

This table covers the remote Swift packages added for the Aberrant editor and the markdown renderer. It does not replace Ghostty's existing notices. Each link points to the license at the resolved source revision. Include the full copyright and license notices in source and binary distributions as required by each license. The links alone are not distribution notices.

| SwiftPM identity | Pin | License at the resolved revision |
| --- | --- | --- |
| `swift-tree-sitter` | 0.10.0 | [BSD-3-Clause](https://github.com/tree-sitter/swift-tree-sitter/blob/f97df585296977d8fcaf644cbde567151d1367b8/LICENSE) |
| `tree-sitter` | 0.25.10 | [MIT](https://github.com/tree-sitter/tree-sitter/blob/da6fe9beb4f7f67beb75914ca8e0d48ae48d6406/LICENSE), plus the [bundled Unicode and ICU notices](https://github.com/tree-sitter/tree-sitter/blob/da6fe9beb4f7f67beb75914ca8e0d48ae48d6406/lib/src/unicode/LICENSE) |
| `tree-sitter-bash` | 0.25.1 | [MIT](https://github.com/tree-sitter/tree-sitter-bash/blob/a06c2e4415e9bc0346c6b86d401879ffb44058f7/LICENSE) |
| `tree-sitter-go` | 0.25.0 | [MIT](https://github.com/tree-sitter/tree-sitter-go/blob/1547678a9da59885853f5f5cc8a99cc203fa2e2c/LICENSE) |
| `tree-sitter-javascript` | 0.23.1 | [MIT](https://github.com/tree-sitter/tree-sitter-javascript/blob/3a837b6f3658ca3618f2022f8707e29739c91364/LICENSE) |
| `tree-sitter-json` | 0.24.8 | [MIT](https://github.com/tree-sitter/tree-sitter-json/blob/ee35a6ebefcef0c5c416c0d1ccec7370cfca5a24/LICENSE) |
| `tree-sitter-markdown` | 0.5.4 | [MIT](https://github.com/tree-sitter-grammars/tree-sitter-markdown/blob/41ff24a6c775492c543b09228aeb98d1cd2b3a0f/LICENSE) |
| `tree-sitter-python` | 0.23.6 | [MIT](https://github.com/tree-sitter/tree-sitter-python/blob/bffb65a8cfe4e46290331dfef0dbf0ef3679de11/LICENSE) |
| `tree-sitter-rust` | 0.24.2 | [MIT](https://github.com/tree-sitter/tree-sitter-rust/blob/77a3747266f4d621d0757825e6b11edcbf991ca5/LICENSE) |
| `tree-sitter-swift` | `82bb3a533e0801fd2bbaa11dc49676e10bf41948` | [MIT](https://github.com/alex-pinkus/tree-sitter-swift/blob/82bb3a533e0801fd2bbaa11dc49676e10bf41948/LICENSE) |
| `tree-sitter-typescript` | 0.23.2 | [MIT](https://github.com/tree-sitter/tree-sitter-typescript/blob/f975a621f4e7f532fe322e13c4f79495e0a7b2e7/LICENSE) for both the TypeScript and TSX modules |
| `tree-sitter-yaml` | 0.7.0 | [MIT](https://github.com/tree-sitter-grammars/tree-sitter-yaml/blob/b733d3f5f5005890f324333dd57e1f0badec5c87/LICENSE) |
| `tree-sitter-zig` | 1.1.2 | [MIT](https://github.com/tree-sitter-grammars/tree-sitter-zig/blob/b670c8df85a1568f498aa5c8cae42f51a90473c0/LICENSE) |
| `swift-markdown-ui` | 2.4.1 | [MIT](https://github.com/gonzalezreal/swift-markdown-ui/blob/5f613358148239d0292c0cef674a3c2314737f9e/LICENSE) |
| `networkimage` | 6.0.1 | [MIT](https://github.com/gonzalezreal/NetworkImage/blob/2849f5323265386e200484b0d0f896e73c3411b9/LICENSE) |
| `swift-cmark` | 0.9.0 | [BSD-2-Clause with bundled MIT and other notices](https://github.com/swiftlang/swift-cmark/blob/08ddb528923cc1a6527e02b7a1aee9e516ca749a/COPYING) for cmark-gfm |

TextKit 2 is an AppKit API. It adds no Swift package. The manifest pins the Tree-sitter C runtime directly so the binding's version range cannot silently change the reviewed runtime version.

`swift-markdown-ui` is the markdown renderer chosen in D29. It is MIT licensed and the README marks it as in maintenance mode, with Textual as its successor. The last release is 2.4.1 (13 Oct 2024) and the last push is 28 Dec 2025. The runner-up, Apple's `swift-markdown` (Apache-2.0, release 0.9.0 on 21 Sep 2026, pushed daily), needs a hand-written attributed-string renderer. Its `swift-snapshot-testing` dependency is test-only and does not resolve for dependents. Only `AberrantMarkdown` imports the vendor, so a swap stays inside that target.

## Ported source

| Source | License | Where |
| --- | --- | --- |
| [t3code](https://github.com/pingdotgg/t3code) `ProjectFaviconResolver`, Copyright (c) 2025 T3 Tools Inc. | [MIT](https://github.com/pingdotgg/t3code/blob/main/LICENSE) | `AberrantCore/Icons/FaviconLinkParser.swift` (port) and `FaviconResolver.swift` (candidate order) |
