import SwiftUI

/// The round picture at the top left of Home, Search and Your Library. It opens the profile menu.
struct ProfileButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { Haptics.tap(); model.showProfile = true } label: {
            Image(systemName: "person.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Theme.surface3))
                // As easy to hit as the buttons on the right, which are 44 points.
                .contentShape(Circle().inset(by: -6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Profile and settings")
        .accessibilityIdentifier("profileButton")
    }
}
