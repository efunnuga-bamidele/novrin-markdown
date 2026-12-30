import MarkdownCore
import NovrinUI
import SwiftUI

private struct Head: View {
    let title, text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 18, weight: .semibold)).accessibilityAddTraits(.isHeader)
            if !text.isEmpty { Text(text).font(.system(size: 13)).foregroundStyle(Tone.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
}
private struct Choice<T: Hashable>: View {
    let name: String, all: [(String, T)]
    @Binding var now: T
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).font(.system(size: 12)).foregroundStyle(Tone.secondary)
            HStack(spacing: 0) {
                ForEach(all, id: \.1) { t, v in
                    Button { now = v } label: { Text(t).font(.system(size: 12, weight: .medium)).lineLimit(1).frame(maxWidth: .infinity).frame(height: 26).background(.white.opacity(now == v ? 0.3 : 0), in: .rect(cornerRadius: 8)).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("\(name): \(t)").accessibilityAddTraits(now == v ? .isSelected : [])
                }
            }
            .background(.white.opacity(0.1), in: .rect(cornerRadius: 8))
        }
    }
}
private struct Switch: View {
    let title: String
    var note = ""
    @Binding var on: Bool
    var body: some View {
        Toggle(isOn: $on) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13))
                if !note.isEmpty { Text(note).font(.system(size: 11)).foregroundStyle(Tone.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch).controlSize(.small)
    }
}
private struct Slide: View {
    let name, value: String
    @Binding var now: Double
    let range: ClosedRange<Double>
    var body: some View {
        HStack { Text(name).font(.system(size: 13)).frame(width: 90, alignment: .leading); Slider(value: $now, in: range).accessibilityLabel(name).accessibilityValue(value); Text(value).font(.system(size: 12)).monospacedDigit().foregroundStyle(Tone.secondary).frame(width: 64, alignment: .trailing) }
    }
}

extension MarkdownModel {
    func kept<T: Equatable>(_ p: WritableKeyPath<Kept, T>) -> Binding<T> { Binding { self.desk.kept[keyPath: p] } set: { v in self.set { $0[keyPath: p] = v } } }
}

/// A web address is opened only after this, and all of it is shown.
struct WebSheet: View {
    let model: MarkdownModel, url: URL, shown: String
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Head(title: "Open this in the browser?", text: "The link in the text goes to this address:")
            ScrollView { Text(shown).font(.system(size: 13, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10) }.frame(maxHeight: 130).background(.black.opacity(0.3), in: .rect(cornerRadius: 10)).accessibilityLabel(shown)
            HStack {
                Spacer()
                Button("Cancel") { model.sheet = nil }.buttonStyle(.chip).keyboardShortcut(.cancelAction)
                Button("Copy") { model.desk.board.clearContents(); model.desk.board.setString(url.absoluteString, forType: .string); model.sheet = nil }.buttonStyle(.chip)
                Button("Open") { model.sheet = nil; model.desk.openOutside(url) }.buttonStyle(.chip).keyboardShortcut(.defaultAction)
            }
        }
    }
}
/// A file that is not a text is never started from here: it could be a program.
struct OutsideSheet: View {
    let model: MarkdownModel, url: URL
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Head(title: "This link goes to another kind of file", text: "Markdown opens only texts. You can look at the file in the Finder.")
            Text(url.path(percentEncoded: false)).font(.system(size: 13, design: .monospaced)).lineLimit(5).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10).background(.black.opacity(0.3), in: .rect(cornerRadius: 10))
            HStack {
                Spacer()
                Button("Cancel") { model.sheet = nil }.buttonStyle(.chip).keyboardShortcut(.cancelAction)
                Button("Show in Finder") { model.sheet = nil; model.desk.showInFinder(url) }.buttonStyle(.chip).keyboardShortcut(.defaultAction)
            }
        }
    }
}

struct ExportSheet: View {
    let model: MarkdownModel
    @State private var kind = MarkdownModel.Kind.pdf
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Head(title: "Export", text: kind == .pdf ? "Pages to print or to send. They break at good places." : kind == .html ? "One file with everything in it, also its pictures." : "A document for Word and other word processors.")
            Choice(name: "As", all: MarkdownModel.Kind.allCases.map { ($0.title, $0) }, now: $kind)
            Choice(name: "Page style", all: PageStyle.all.map { ($0.name, $0.id) }, now: model.kept(\.style))
            switch kind {
            case .pdf:
                Choice(name: "Paper", all: [("A4", Pager.Sheet.a4.rawValue), ("Letter", Pager.Sheet.letter.rawValue)], now: model.kept(\.sheet))
                Switch(title: "Page numbers", on: model.kept(\.hasNumbers))
            case .html:
                Switch(title: "Keep HTML of the text as it is", note: "Off: it is shown as text. On: only for texts you trust, it can run something in the browser.", on: model.kept(\.usesHTML))
                Switch(title: "Pictures from the web", note: "Off: a note takes their place. On: whoever opens the page loads them from the web.", on: model.kept(\.loadsWeb))
            case .word: EmptyView()
            }
            HStack {
                Spacer()
                Button("Cancel") { model.sheet = nil }.buttonStyle(.chip).keyboardShortcut(.cancelAction)
                Button("Export…") { if let d = model.current { Task { await model.export(kind, d) } } }.buttonStyle(.chip).keyboardShortcut(.defaultAction)
            }
        }
    }
}

struct LooksSheet: View {
    let model: MarkdownModel
    var body: some View {
        let k = model.desk.kept
        VStack(alignment: .leading, spacing: 16) {
            Head(title: "Looks and writing", text: "")
            Choice(name: "Light or dark", all: [("As the Mac", Kept.Look.system), ("Light", .light), ("Dark", .dark)], now: model.kept(\.look))
            Choice(name: "Letters while writing", all: [("Plain", Kept.Letter.sans), ("Book", .serif), ("Typewriter", .mono), ("Round", .round)], now: model.kept(\.letter))
            VStack(spacing: 6) {
                Slide(name: "Size", value: "\(Int(k.size.rounded()))", now: Binding { k.size } set: { v in model.set { $0.size = v.rounded() } }, range: 11...28)
                Slide(name: "Line width", value: "\(Int(k.width.rounded())) signs", now: Binding { k.width } set: { v in model.set { $0.width = v.rounded() } }, range: 45...130)
            }
            Choice(name: "Page style", all: PageStyle.all.map { ($0.name, $0.id) }, now: model.kept(\.style))
            Choice(name: "Focus", all: [("Off", Kept.Focus.off), ("Sentence", .sentence), ("Paragraph", .paragraph)], now: model.kept(\.focus))
            VStack(spacing: 9) {
                Switch(title: "Keep the line in the middle", note: "As on a typewriter.", on: model.kept(\.isTypewriter))
                Switch(title: "Check spelling", on: model.kept(\.spells))
                Switch(title: "Copy pictures beside the text", note: "Off: a picture you drop in is only linked where it is.", on: model.kept(\.copiesPictures))
            }
            HStack { Spacer(); Button("Done") { model.sheet = nil }.buttonStyle(.chip).keyboardShortcut(.defaultAction) }
        }
    }
}
