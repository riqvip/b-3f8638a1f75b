import SwiftUI

/// Confirm and prompt dialogs that read like the web's `dialogs.confirm` / `dialogs.prompt`:
/// `if await model.dialogs.confirm(...)`. One alert at the root shows whichever is open.
@Observable
final class Dialogs {
    struct Confirm: Identifiable {
        let id = UUID()
        var title: String
        var message: String?
        var confirmLabel: String
        var cancelLabel: String
        var danger: Bool
        fileprivate var done: (Bool) -> Void
    }

    struct Prompt: Identifiable {
        let id = UUID()
        var title: String
        var label: String
        var value: String
        var confirmLabel: String
        var message: String?
        var maxLength: Int
        fileprivate var done: (String?) -> Void
    }

    var confirmOpen: Confirm?
    var promptOpen: Prompt?
    var promptText = ""
    /// How many sheets are stacked; dialogs show on the top one.
    var depth = 0

    func confirm(title: String, message: String? = nil, confirmLabel: String = "OK", cancelLabel: String = "Cancel",
                 danger: Bool = false) async -> Bool {
        await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            confirmOpen?.done(false)
            confirmOpen = Confirm(title: title, message: message, confirmLabel: confirmLabel, cancelLabel: cancelLabel,
                                  danger: danger, done: { c.resume(returning: $0) })
        }
    }

    func prompt(title: String, label: String, value: String = "", confirmLabel: String = "Save", message: String? = nil,
                maxLength: Int = 200) async -> String? {
        await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            promptOpen?.done(nil)
            promptText = value
            promptOpen = Prompt(title: title, label: label, value: value, confirmLabel: confirmLabel, message: message,
                                maxLength: maxLength, done: { c.resume(returning: $0) })
        }
    }

    func finishConfirm(_ ok: Bool) {
        let open = confirmOpen
        confirmOpen = nil
        open?.done(ok)
    }

    func finishPrompt(_ value: String?) {
        let open = promptOpen
        promptOpen = nil
        open?.done(value.map { String($0.prefix(open?.maxLength ?? 200)) })
    }
}

/// Shows the app's open confirm or prompt on the topmost screen: the root, or the sheet or
/// cover on top of it (an alert on a screen under a sheet would never appear).
struct DialogHost: ViewModifier {
    @Environment(AppModel.self) private var model
    var level = 0

    func body(content: Content) -> some View {
        @Bindable var dialogs = model.dialogs
        let top = model.dialogs.depth == level
        content
            .alert(dialogs.confirmOpen?.title ?? "", isPresented: Binding(
                get: { top && dialogs.confirmOpen != nil },
                set: { if !$0, dialogs.confirmOpen != nil { dialogs.finishConfirm(false) } })) {
                if let c = dialogs.confirmOpen {
                    Button(c.confirmLabel, role: c.danger ? .destructive : nil) { dialogs.finishConfirm(true) }
                    Button(c.cancelLabel, role: .cancel) { dialogs.finishConfirm(false) }
                }
            } message: {
                if let m = dialogs.confirmOpen?.message { Text(m) }
            }
            .alert(dialogs.promptOpen?.title ?? "", isPresented: Binding(
                get: { top && dialogs.promptOpen != nil },
                set: { if !$0, dialogs.promptOpen != nil { dialogs.finishPrompt(nil) } })) {
                if let p = dialogs.promptOpen {
                    TextField(p.label, text: $dialogs.promptText)
                    Button(p.confirmLabel) { dialogs.finishPrompt(dialogs.promptText) }
                    Button("Cancel", role: .cancel) { dialogs.finishPrompt(nil) }
                }
            } message: {
                if let m = dialogs.promptOpen?.message { Text(m) }
            }
    }
}

/// For a sheet or cover: its own dialog host, one level above whatever presented it.
struct SheetDialogHost: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var level = 0

    func body(content: Content) -> some View {
        content
            .modifier(DialogHost(level: level))
            .onAppear { model.dialogs.depth += 1; level = model.dialogs.depth }
            .onDisappear { model.dialogs.depth -= 1 }
    }
}

extension View {
    func dialogHost() -> some View { modifier(DialogHost()) }
    /// Put on every sheet and full-screen cover's content.
    func sheetDialogs() -> some View { modifier(SheetDialogHost()) }
}
