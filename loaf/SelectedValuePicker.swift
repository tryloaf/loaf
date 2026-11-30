import AppKit
import SwiftUI

struct SelectedValuePicker<Value: Hashable, Choices: View>: View {
    let title: String
    @Binding var selection: Value
    let selectedTitle: String
    @ViewBuilder let choices: Choices
    init(_ title: String, selection: Binding<Value>, selectedTitle: String, @ViewBuilder content: () -> Choices) {
        self.title = title
        self._selection = selection
        self.selectedTitle = selectedTitle
        self.choices = content()
    }
    static func width(for title: String) -> CGFloat {
        min(
            260,
            max(50, ceil((title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width) + 28))
    }
    var body: some View {
        HStack(spacing: 12) {
            Text(title).layoutPriority(1)
            Spacer(minLength: 8)
            Menu {
                Picker(title, selection: $selection) { choices }.pickerStyle(.inline).labelsHidden()
            } label: {
                Text(selectedTitle).lineLimit(1).truncationMode(.middle)
            }
            .menuStyle(.borderlessButton)
            .frame(width: Self.width(for: selectedTitle), alignment: .trailing)
            .accessibilityLabel(title).accessibilityValue(selectedTitle).help(selectedTitle)
        }
    }
}
