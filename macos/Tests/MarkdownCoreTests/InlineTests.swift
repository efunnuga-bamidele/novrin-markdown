import Foundation
import Testing
@testable import MarkdownCore

private func check(_ cases: [(String, String)], _ at: SourceLocation = #_sourceLocation) {
    for (a, b) in cases { let got = html(text(a)); #expect(got == "<p>" + text(b) + "</p>\n", "\(a.debugDescription)", sourceLocation: at) }
}

struct InlineTests {
    @Test func escapesAndNamedSigns() { check([
        (##"\!\"\#\$\%\&\'\(\)\*\+\,\-\.\/\:\;\<\=\>\?\@\[\\\]\^\_\`\{\|\}\~"##, "!&quot;#$%&amp;'()*+,-./:;&lt;=&gt;?@[\\]^_`{|}~"),
        (#"\→\A\a\ \3\φ\«"#, #"\→\A\a\ \3\φ\«"#),
        (#"\*no* \<br/> \[no](/a) \`no` \&ouml;"#, "*no* &lt;br/&gt; [no](/a) `no` &amp;ouml;"),
        (#"\\*em*"#, #"\<em>em</em>"#), ("a\\\nb", "a<br />\nb"), (#"`` \[\` ``"#, #"<code>\[\`</code>"#),
        ("&nbsp; &amp; &copy; &AElig; &Dcaron;\n&frac34; &HilbertSpace; &ClockwiseContourIntegral;", "\u{A0} &amp; © Æ Ď\n¾ ℋ ∲"),
        ("&#35; &#1234; &#992; &#0;", "# Ӓ Ϡ \u{FFFD}"), ("&#X22; &#XD06; &#xcab;", "&quot; ആ ಫ"),
        ("&nbsp &x; &#; &#x;\n&#87654321;\n&#abcdef0;\n&hi?;", "&amp;nbsp &amp;x; &amp;#; &amp;#x;\n&amp;#87654321;\n&amp;#abcdef0;\n&amp;hi?;"),
        ("&copy", "&amp;copy"), ("&#42;a&#42;", "*a*"), ("a&#10;&#10;b", "a\n\nb"),
        ("[a](/b&auml; \"&ouml;\")", "<a href=\"/b%C3%A4\" title=\"ö\">a</a>"),
    ]) }

    @Test func code() { check([
        ("`a`", "<code>a</code>"), ("`` a ` b ``", "<code>a ` b</code>"), ("` `` `", "<code>``</code>"), ("`  ``  `", "<code> `` </code>"), ("` a`", "<code> a</code>"), ("`\u{A0}b\u{A0}`", "<code>\u{A0}b\u{A0}</code>"),
        ("` `\n`  `", "<code> </code>\n<code>  </code>"), ("``\na\nb  \nc\n``", "<code>a b   c</code>"),
        ("`a\\`b`", "<code>a\\</code>b`"), ("*a`*`", "*a<code>*</code>"), ("[no `a](/b`)", "[no <code>a](/b</code>)"),
        ("`<a href=\"`\">`", "<code>&lt;a href=&quot;</code>&quot;&gt;`"), ("<a href=\"`\">`", "<a href=\"`\">`"), ("```a``", "```a``"), ("`a", "`a"), ("`a``b``", "`a<code>b</code>"),
    ]) }

    @Test func emphasis() { check([
        ("*a b*", "<em>a b</em>"), ("a * b c*", "a * b c*"), ("a*\"b\"*", "a*&quot;b&quot;*"), ("*\u{A0}a\u{A0}*", "*\u{A0}a\u{A0}*"), ("*$*a.\n\n", "*$*a."), ("a*b*", "a<em>b</em>"), ("5*6*78", "5<em>6</em>78"),
        ("_a b_", "<em>a b</em>"), ("_ a b_", "_ a b_"), ("a_\"b\"_", "a_&quot;b&quot;_"), ("a_b_", "a_b_"), ("5_6_78", "5_6_78"), ("при_стан_", "при_стан_"), ("a_\"b\"_c", "a_&quot;b&quot;_c"), ("a-_(b)_", "a-<em>(b)</em>"),
        ("_a*", "_a*"), ("*a b *", "*a b *"), ("*a b\n*", "*a b\n*"), ("*(*a)", "*(*a)"), ("*(*a*)*", "<em>(<em>a</em>)</em>"), ("*a*b", "<em>a</em>b"),
        ("_a b _", "_a b _"), ("_(_a)", "_(_a)"), ("_(_a_)_", "<em>(<em>a</em>)</em>"), ("_a_b", "_a_b"), ("_a_b_c_", "<em>a_b_c</em>"), ("_(a)_.", "<em>(a)</em>."),
        ("**a b**", "<strong>a b</strong>"), ("** a b**", "** a b**"), ("a**\"b\"**", "a**&quot;b&quot;**"), ("a**b**", "a<strong>b</strong>"),
        ("__a b__", "<strong>a b</strong>"), ("__ a b__", "__ a b__"), ("a__b__", "a__b__"), ("__a, __b__, c__", "<strong>a, <strong>b</strong>, c</strong>"), ("a-__(b)__", "a-<strong>(b)</strong>"),
        ("**a b **", "**a b **"), ("**(**a)", "**(**a)"), ("*(**a**)*", "<em>(<strong>a</strong>)</em>"), ("**a \"*b*\" c**", "<strong>a &quot;<em>b</em>&quot; c</strong>"), ("**a**b", "<strong>a</strong>b"),
        ("__a__b", "__a__b"), ("__a__b__c__", "<strong>a__b__c</strong>"),
        ("*a [b](/c)*", "<em>a <a href=\"/c\">b</a></em>"), ("*a\nb*", "<em>a\nb</em>"), ("_a __b__ c_", "<em>a <strong>b</strong> c</em>"), ("__a_ b_", "<em><em>a</em> b</em>"), ("*a **b***", "<em>a <strong>b</strong></em>"),
        ("*a **b** c*", "<em>a <strong>b</strong> c</em>"), ("*a**b**c*", "<em>a<strong>b</strong>c</em>"), ("*a**b*", "<em>a**b</em>"), ("***a** b*", "<em><strong>a</strong> b</em>"), ("*a**b***", "<em>a<strong>b</strong></em>"),
        ("a***b***c", "a<em><strong>b</strong></em>c"), ("a******b*********c", "a<strong><strong><strong>b</strong></strong></strong>***c"),
        ("** no em", "** no em"), ("**** no", "**** no"), ("**a [b](/c)**", "<strong>a <a href=\"/c\">b</a></strong>"), ("__a _b_ c__", "<strong>a <em>b</em> c</strong>"), ("__a __b__ c__", "<strong>a <strong>b</strong> c</strong>"), ("****a** b**", "<strong><strong>a</strong> b</strong>"),
        ("**a*b*c**", "<strong>a<em>b</em>c</strong>"), ("***a* b**", "<strong><em>a</em> b</strong>"), ("**a *b***", "<strong>a <em>b</em></strong>"),
        ("a ***", "a ***"), ("a *\\**", "a <em>*</em>"), ("a *_*", "a <em>_</em>"), ("a *****", "a *****"), ("a **\\***", "a <strong>*</strong>"), ("**a*", "*<em>a</em>"), ("*a**", "<em>a</em>*"), ("***a**", "*<strong>a</strong>"), ("****a*", "***<em>a</em>"), ("**a***", "<strong>a</strong>*"), ("*a****", "<em>a</em>***"),
        ("a _\\__", "a <em>_</em>"), ("__a_", "_<em>a</em>"), ("_a__", "<em>a</em>_"), ("____a_", "___<em>a</em>"),
        ("*_a_*", "<em><em>a</em></em>"), ("**__a__**", "<strong><strong>a</strong></strong>"), ("******a******", "<strong><strong><strong>a</strong></strong></strong>"), ("***a***", "<em><strong>a</strong></em>"), ("_____a_____", "<em><strong><strong>a</strong></strong></em>"),
        ("*a _b* c_", "<em>a _b</em> c_"), ("*a __b *c d__ e*", "<em>a <strong>b *c d</strong> e</em>"), ("**a **b c**", "**a <strong>b c</strong>"), ("*a *b c*", "*a <em>b c</em>"),
        ("*[a*](/b)", "*<a href=\"/b\">a*</a>"), ("_a [b_](/c)", "_a <a href=\"/c\">b_</a>"), ("*<img src=\"a\" title=\"*\"/>", "*<img src=\"a\" title=\"*\"/>"), ("*a `*`*", "<em>a <code>*</code></em>"), ("**a<https://b.c/?q=**>", "**a<a href=\"https://b.c/?q=**\">https://b.c/?q=**</a>"),
        ("*€*a", "*€*a"),
    ]) }

    @Test func links() { check([
        ("[a](/b \"c\")", "<a href=\"/b\" title=\"c\">a</a>"), ("[](/b)", "<a href=\"/b\"></a>"), ("[a]()", "<a href=\"\">a</a>"), ("[a](<>)", "<a href=\"\">a</a>"), ("[a](/b c)", "[a](/b c)"), ("[a](</b c>)", "<a href=\"/b%20c\">a</a>"), ("[a](b\nc)", "[a](b\nc)"), ("[a](<b\nc>)", "[a](<b\nc>)"),
        ("[a](<b)c>)", "<a href=\"b)c\">a</a>"), ("[a](<b\\>)", "[a](&lt;b&gt;)"), ("[a](\\(b\\))", "<a href=\"(b)\">a</a>"), ("[a](b(and(c)))", "<a href=\"b(and(c))\">a</a>"), ("[a](b(c)", "[a](b(c)"), ("[a](b\\(c)", "<a href=\"b(c\">a</a>"), ("[a](b\\)\\:)", "<a href=\"b):\">a</a>"),
        ("[a](#f)", "<a href=\"#f\">a</a>"), ("[a](b\\c)", "<a href=\"b%5Cc\">a</a>"), ("[a](b%20c&auml;)", "<a href=\"b%20c%C3%A4\">a</a>"), ("[a](\"t\")", "<a href=\"%22t%22\">a</a>"),
        ("[a](/b 't') [a](/b (t))", "<a href=\"/b\" title=\"t\">a</a> <a href=\"/b\" title=\"t\">a</a>"), ("[a](/b\u{A0}\"t\")", "<a href=\"/b%C2%A0%22t%22\">a</a>"), ("[a](/b \"t \"and\" t\")", "[a](/b &quot;t &quot;and&quot; t&quot;)"), ("[a](/b 't \"and\" t')", "<a href=\"/b\" title=\"t &quot;and&quot; t\">a</a>"),
        ("[a](   /b\n  \"t\"  )", "<a href=\"/b\" title=\"t\">a</a>"), ("[a] (/b)", "[a] (/b)"), ("[a [b [c]]](/d)", "<a href=\"/d\">a [b [c]]</a>"), ("[a] b](/c)", "[a] b](/c)"), ("[a [b](/c)", "[a <a href=\"/c\">b</a>"), ("[a \\[b](/c)", "<a href=\"/c\">a [b</a>"),
        ("[a *b **c** `d`*](/e)", "<a href=\"/e\">a <em>b <strong>c</strong> <code>d</code></em></a>"), ("[![a](b.jpg)](/c)", "<a href=\"/c\"><img src=\"b.jpg\" alt=\"a\" /></a>"), ("[a [b](/c)](/d)", "[a <a href=\"/c\">b</a>](/d)"), ("[a *b [c](/d)*](/d)", "[a <em>b <a href=\"/d\">c</a></em>](/d)"),
        ("![[[a](u1)](u2)](u3)", "<img src=\"u3\" alt=\"[a](u2)\" />"), ("*[a*](/b)", "*<a href=\"/b\">a*</a>"), ("*a [b* c]", "<em>a [b</em> c]"), ("[a <b c=\"](d)\">", "[a <b c=\"](d)\">"), ("[a`](/b)`", "[a<code>](/b)</code>"),
    ]) }

    @Test func linksByName() {
        let d = "\n\n[bar]: /url \"t\"\n[foo]: /f\n[ẞ]: /s\n[*x* y]: /x\n[a\\]b]: /ab\n[ref[]: /no"
        for (a, b) in [
            ("[a][bar]", "<a href=\"/url\" title=\"t\">a</a>"), ("[a [b [c]]][bar]", "<a href=\"/url\" title=\"t\">a [b [c]]</a>"), ("[a \\[b][bar]", "<a href=\"/url\" title=\"t\">a [b</a>"), ("[a][BaR]", "<a href=\"/url\" title=\"t\">a</a>"), ("[SS]", "<a href=\"/s\">SS</a>"),
            ("[a [b](/c)][bar]", "[a <a href=\"/c\">b</a>]<a href=\"/url\" title=\"t\">bar</a>"), ("*[a*][bar]", "*<a href=\"/url\" title=\"t\">a*</a>"), ("[a]\n[bar]", "[a]\n<a href=\"/url\" title=\"t\">bar</a>"), ("[a] [bar]", "[a] <a href=\"/url\" title=\"t\">bar</a>"),
            ("[bar][]", "<a href=\"/url\" title=\"t\">bar</a>"), ("[*x* y][]", "<a href=\"/x\"><em>x</em> y</a>"), ("[bar] \n[]", "<a href=\"/url\" title=\"t\">bar</a>\n[]"), ("[bar]", "<a href=\"/url\" title=\"t\">bar</a>"), ("[[*x* y]]", "[<a href=\"/x\"><em>x</em> y</a>]"), ("[[z [bar]", "[[z <a href=\"/url\" title=\"t\">bar</a>"),
            ("[bar] z", "<a href=\"/url\" title=\"t\">bar</a> z"), ("\\[bar]", "[bar]"), ("[bar](no x)", "<a href=\"/url\" title=\"t\">bar</a>(no x)"), ("[bar]()", "<a href=\"\">bar</a>"), ("[z][bar][foo]", "<a href=\"/url\" title=\"t\">z</a><a href=\"/f\">foo</a>"), ("[a][none]", "[a][none]"), ("[a\\]b]", "<a href=\"/ab\">a]b</a>"),
            ("![bar]", "<img src=\"/url\" alt=\"bar\" title=\"t\" />"), ("![w *b* x][foo]", "<img src=\"/f\" alt=\"w b x\" />"), ("!\\[bar]", "![bar]"), ("\\![bar]", "!<a href=\"/url\" title=\"t\">bar</a>"), ("![a](/p \"q\")", "<img src=\"/p\" alt=\"a\" title=\"q\" />"), ("![](/p)", "<img src=\"/p\" alt=\"\" />"),
        ] { let got = html(a + d); #expect(got.hasPrefix("<p>" + b + "</p>\n"), "\(a): \(got)") }
    }

    @Test func addressesInSigns() { check([
        ("<http://a.b>", "<a href=\"http://a.b\">http://a.b</a>"), ("<https://a.b/?q=c&d=e>", "<a href=\"https://a.b/?q=c&amp;d=e\">https://a.b/?q=c&amp;d=e</a>"), ("<irc://a.b:2/c>", "<a href=\"irc://a.b:2/c\">irc://a.b:2/c</a>"), ("<MAILTO:A@B.C>", "<a href=\"MAILTO:A@B.C\">MAILTO:A@B.C</a>"), ("<a+b+c:d>", "<a href=\"a+b+c:d\">a+b+c:d</a>"), ("<localhost:5001/a>", "<a href=\"localhost:5001/a\">localhost:5001/a</a>"),
        ("<a b://c>", "&lt;a b://c&gt;"), ("<http://a.b/\\[\\>", "<a href=\"http://a.b/%5C%5B%5C\">http://a.b/\\[\\</a>"), ("<a@b.example>", "<a href=\"mailto:a@b.example\">a@b.example</a>"), ("<a+s@b-c0.com>", "<a href=\"mailto:a+s@b-c0.com\">a+s@b-c0.com</a>"),
        ("<a\\+@b.c>", "&lt;a+@b.c&gt;"), ("<>", "&lt;&gt;"), ("< http://a >", "&lt; <a href=\"http://a\">http://a</a> &gt;"), ("<m:abc>", "&lt;m:abc&gt;"), ("<a.b.c>", "&lt;a.b.c&gt;"),
    ]) }

    @Test func rawHTML() { check([
        ("<a><b1><c-d>", "<a><b1><c-d>"), ("<a/><b2/>", "<a/><b2/>"), ("<a  /><b2\nd=\"e\" >", "<a  /><b2\nd=\"e\" >"), ("<a b=\"c\" d = 'e <em>\"</em>'\n_f z:g />", "<a b=\"c\" d = 'e <em>\"</em>'\n_f z:g />"), ("a <R b=\"c\"/>", "a <R b=\"c\"/>"),
        ("<33> <__>", "&lt;33&gt; &lt;__&gt;"), ("<a h*#r=\"b\">", "&lt;a h*#r=&quot;b&quot;&gt;"), ("<a b=\"c'> <a b=c'>", "&lt;a b=&quot;c'&gt; &lt;a b=c'&gt;"), ("< a><\nb><c/ >", "&lt; a&gt;&lt;\nb&gt;&lt;c/ &gt;"), ("<a b='c'd=e>", "&lt;a b='c'd=e&gt;"),
        ("z </a></b >", "z </a></b >"), ("</a b=\"c\">", "&lt;/a b=&quot;c&quot;&gt;"), ("a <!-- b -\nc - d -->", "a <!-- b -\nc - d -->"), ("a <!--> b -->", "a <!--> b --&gt;"), ("a <!---> b -->", "a <!---> b --&gt;"), ("a <?b c;?>", "a <?b c;?>"), ("a <!B c d>", "a <!B c d>"), ("a <![CDATA[>&<]]>", "a <![CDATA[>&<]]>"),
        ("a <b c=\"&ouml;\">", "a <b c=\"&ouml;\">"), ("a <b c=\"\\*\">", "a <b c=\"\\*\">"),
    ]) }

    @Test func lineEnds() { check([
        ("a  \nb", "a<br />\nb"), ("a\\\nb", "a<br />\nb"), ("a       \nb", "a<br />\nb"), ("a  \n     b", "a<br />\nb"), ("a\\\n     b", "a<br />\nb"), ("*a  \nb*", "<em>a<br />\nb</em>"), ("`a  \nb`", "<code>a   b</code>"), ("`a\\\nb`", "<code>a\\ b</code>"),
        ("<a b=\"c  \nd\">", "<a b=\"c  \nd\">"), ("a\\", "a\\"), ("a  ", "a"), ("a \n b", "a\nb"), ("a\nb", "a\nb"),
    ]) }

    @Test func fromGitHub() { check([
        ("~~a~~ b ~c~", "<del>a</del> b <del>c</del>"), ("b ~~~a~~~", "b ~~~a~~~"), ("~~a~", "~~a~"), ("**~~a~~**", "<strong><del>a</del></strong>"),
        ("www.a.org", "<a href=\"http://www.a.org\">www.a.org</a>"), ("Go to www.a.org/help now.", "Go to <a href=\"http://www.a.org/help\">www.a.org/help</a> now."), ("www.a.org.\n\nx".components(separatedBy: "\n")[0], "<a href=\"http://www.a.org\">www.a.org</a>."),
        ("(www.a.com/s?q=M+(b))", "(<a href=\"http://www.a.com/s?q=M+(b)\">www.a.com/s?q=M+(b)</a>)"), ("(www.a.com/s?q=M+(b)))", "(<a href=\"http://www.a.com/s?q=M+(b)\">www.a.com/s?q=M+(b)</a>))"), ("www.a.com/s?q=a&hl;", "<a href=\"http://www.a.com/s?q=a\">www.a.com/s?q=a</a>&amp;hl;"),
        ("www.a.com/he<lp", "<a href=\"http://www.a.com/he\">www.a.com/he</a>&lt;lp"), ("https://b.c/?s=(1).", "<a href=\"https://b.c/?s=(1)\">https://b.c/?s=(1)</a>."), ("**https://b.c**", "<strong><a href=\"https://b.c\">https://b.c</a></strong>"),
        ("foo@bar.baz a.b-c_d@a.b. a.b-c_d@a.b-", "<a href=\"mailto:foo@bar.baz\">foo@bar.baz</a> <a href=\"mailto:a.b-c_d@a.b\">a.b-c_d@a.b</a>. a.b-c_d@a.b-"),
        ("[https://b.c](/d)", "<a href=\"/d\">https://b.c</a>"), ("xhttp://a.b www. http:// @a.b a@b", "xhttp://a.b www. http:// @a.b a@b"),
    ]) }

    /// Every token has its place in the source, in order and without gaps in what is not a sign of a block.
    @Test func placesInTheSource() {
        let s = "> *a* `b`\n> [c](d) &amp; \\*x\n"
        let u = Array(s.utf16), p = Paper(u)
        let b = p.tops[0].blocks[0].children[0]
        let t = u.withUnsafeBufferPointer { InlineParser.parse(Leaf($0, b.pieces, 0), p.references) }
        func at(_ r: Range<Int>) -> String { String(decoding: u[r], as: UTF16.self) }
        #expect(t.map { at($0.range) } == ["*", "a", "*", " ", "`b`", "\n", "[", "c", "](d)", " &amp; \\*x"])
    }
}
