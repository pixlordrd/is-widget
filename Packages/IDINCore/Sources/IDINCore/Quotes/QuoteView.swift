import SwiftUI

/// The idle-screen quote: one line of encouragement, attributed, kept quiet enough
/// that it never competes with the task field.
///
/// The line is set in a serif face so it reads as a quotation rather than as more
/// interface text; the attribution stays in the system face.
public struct QuoteView: View {
    private let quote: Quote
    private let compact: Bool

    public init(quote: Quote, compact: Bool = false) {
        self.quote = quote
        self.compact = compact
    }

    public var body: some View {
        VStack(alignment: compact ? .leading : .center, spacing: compact ? 6 : 4) {
            Text(compact ? quote.text : "“\(quote.text)”")
                .font(.system(size: compact ? 14 : 13, weight: .regular, design: .serif))
                .italic()
                .foregroundStyle(compact ? AnyShapeStyle(.primary.opacity(0.88)) : AnyShapeStyle(.secondary))
                .lineSpacing(compact ? 2 : 0)
                .lineLimit(4)
                .minimumScaleFactor(0.9)
                .fixedSize(horizontal: false, vertical: true)

            Text("— \(quote.author)")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(compact ? .secondary : .tertiary)
        }
        .multilineTextAlignment(compact ? .leading : .center)
        .frame(maxWidth: .infinity, alignment: compact ? .leading : .center)
        .animation(.easeInOut(duration: 0.25), value: quote.id)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(quote.text), \(quote.author)")
    }
}
