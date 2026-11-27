import AberrantCore
import Testing

struct FaviconLinkParserTests {
    @Test func htmlLinkTagsYieldIconHrefsInDocumentOrder() {
        let html = """
        <head>
          <link rel="stylesheet" href="/app.css">
          <LINK HREF='/brand/mark.svg?v=3#x' REL='Shortcut ICON' type="image/svg+xml">
          <link href=plain.png rel=icon>
          <link rel="apple-touch-icon-precomposed" href="/touch.png">
          <link rel="icon" href="">
        </head>
        """
        #expect(FaviconLinkParser.iconHrefs(in: html) == ["/brand/mark.svg", "plain.png"])
    }

    @Test func jsxLinksSkipExpressionHrefs() {
        let jsx = """
        return (<>
          <link rel="icon" href={logoUrl} />
          <link rel="icon" href="/logo.svg" />
        </>)
        """
        #expect(FaviconLinkParser.iconHrefs(in: jsx) == ["/logo.svg"])
    }

    @Test func objectLiteralLinksInRouteFilesAreFound() {
        let route = """
        links: () => [
          { rel: "stylesheet", href: "/app.css" },
          { href: "/favicon-32.png?v=2", rel: "icon", type: "image/png" },
          { rel: 'shortcut icon', href: '/old.ico' },
        ]
        """
        #expect(FaviconLinkParser.iconHrefs(in: route) == ["/favicon-32.png", "/old.ico"])
    }

    @Test func candidatePathsTryPublicFirstAndDropRemoteOrUnsafeHrefs() {
        let html = """
        <link rel="icon" href="/my%20icon.svg">
        <link rel="icon" href="https://cdn.example.com/x.png">
        <link rel="icon" href="//cdn.example.com/y.png">
        <link rel="icon" href="data:image/png;base64,AAAA">
        <link rel="icon" href="nul%00.png">
        <link rel="icon" href="  img/a.png ">
        """
        #expect(FaviconLinkParser.candidatePaths(in: html) == [
            "public/my icon.svg", "my icon.svg",
            "public/img/a.png", "img/a.png",
        ])
    }

    @Test func sourceWithoutIconsYieldsNothing() {
        #expect(FaviconLinkParser.candidatePaths(in: "<link rel=\"preload\" href=\"/a.js\">") == [])
        #expect(FaviconLinkParser.sourceFiles.first == "index.html")
    }
}
