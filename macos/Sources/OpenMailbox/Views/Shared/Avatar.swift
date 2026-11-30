import MailCore
import SwiftUI

/// The mobile app's palettes (src/theme.ts).
enum Palette {
    private static let accounts: [UInt32] = [0x109BE6, 0x34C759, 0xFF9500, 0xAF52DE, 0xFF2D55, 0x5AC8FA, 0xFFCC00, 0x8E8E93]
    private static let avatars: [UInt32] = [0x5E8BDE, 0x3FAE8C, 0xD9822B, 0x9B6BD3, 0xD4577B, 0x4AA3C9, 0x8A9A3B, 0xC46A4F]

    static let brand = color(0x109BE6)

    static func account(_ index: UInt32) -> Color {
        color(accounts[Int(index) % accounts.count])
    }

    static func avatar(_ seed: String) -> Color {
        var hash: Int32 = 0
        for unit in seed.utf16 { hash = hash &* 31 &+ Int32(unit) }
        return color(avatars[Int(hash.magnitude) % avatars.count])
    }

    static func color(_ rgb: UInt32) -> Color {
        Color(red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }
}

struct AvatarView: View {
    let address: Address?
    var size: CGFloat = 32
    @AppStorage(Preferences.contactPictures) private var contactPictures = true
    @State private var image: NSImage?

    private var email: String { address?.email ?? "" }

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .background(Color.white)
            } else {
                Palette.avatar(email.lowercased())
                Text(Addresses.initials(address))
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .task(id: "\(email)-\(contactPictures)") {
            image = nil
            guard contactPictures, !email.isEmpty else { return }
            image = await AvatarStore.shared.image(for: email)
        }
        .accessibilityHidden(true)
    }
}
