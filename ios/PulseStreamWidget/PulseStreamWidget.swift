// SPDX-License-Identifier: AGPL-3.0-only
//
// Home-screen widget, like the console card of the app: key art of the
// last game, console name, game and play time, "Jouer" (opens
// pulsestream://play, which starts Remote Play on the last console).
// The app shares the data through the app group (home_widget).

import ImageIO
import Security
import SwiftUI
import UIKit
import WidgetKit

// Entitlements of the provisioning profile the signer embedded.
private let profile: [String: Any] = {
  guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
    let data = try? Data(contentsOf: url),
    let text = String(data: data, encoding: .isoLatin1),
    let start = text.range(of: "<?xml"), let end = text.range(of: "</plist>"),
    let xml = String(text[start.lowerBound..<end.upperBound]).data(using: .isoLatin1),
    let plist = try? PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any]
  else { return [:] }
  return plist
}()
private let entitlements = profile["Entitlements"] as? [String: Any] ?? [:]

// Same groups as the app; sideloading tools rename them, so read the real
// ones from the profile, plus names derived from the renamed bundle id.
private let appGroups: [String] = {
  var out = entitlements["com.apple.security.application-groups"] as? [String] ?? []
  var bid = Bundle.main.bundleIdentifier ?? "com.pulsestream.app.widget"
  if bid.hasSuffix(".widget") { bid.removeLast(".widget".count) }
  for g in ["group." + bid, "group.com.pulsestream.app"] where !out.contains(g) { out.append(g) }
  return out
}()

// Fallback when the signer gave no app group: a keychain group shared with
// the app (same rules as PlaybridgeCorePlugin keychainGroups).
private let keychainGroups: [String] = {
  var out: [String] = []
  for g in entitlements["keychain-access-groups"] as? [String] ?? [] {
    let s = g.hasSuffix("*") ? String(g.dropLast()) + "com.pulsestream.shared" : g
    if !out.contains(s) { out.append(s) }
  }
  let team = (profile["ApplicationIdentifierPrefix"] as? [String])?.first ?? (profile["TeamIdentifier"] as? [String])?.first
  if let t = team, !out.contains(t + ".com.pulsestream.shared") { out.insert(t + ".com.pulsestream.shared", at: 0) }
  return out
}()

private func groupOK(_ g: String) -> Bool {
  FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g) != nil
}

/// The data the app shared: app group, keychain, else asked to the running
/// app on 127.0.0.1 (copy kept for when the app is closed).
private func sharedData() async -> [String: String]? {
  if let d = storedData() { return d }
  if let u = URL(string: "http://127.0.0.1:47591/widget"),
    let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: u, timeoutInterval: 2)),
    let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String], obj["console"] != nil
  {
    UserDefaults.standard.set(obj, forKey: "lastData")
    return obj
  }
  return UserDefaults.standard.dictionary(forKey: "lastData") as? [String: String]
}

private func storedData() -> [String: String]? {
  for g in appGroups where groupOK(g) {
    if let d = UserDefaults(suiteName: g), d.string(forKey: "console") != nil {
      var out: [String: String] = [:]
      for k in ["console", "game", "hours", "image", "logo"] { out[k] = d.string(forKey: k) ?? "" }
      return out
    }
  }
  for kg in keychainGroups {
    let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "PulseStreamWidget",
                            kSecAttrAccount as String: "data", kSecAttrAccessGroup as String: kg,
                            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
    var item: CFTypeRef?
    if SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String] { return obj }
  }
  return nil
}

/// Why the widget has nothing to show (displayed instead of the game).
private func diagnostic() -> String {
  return "Ouvre PulseStream une fois"
}

struct PlayEntry: TimelineEntry {
  let date: Date
  let console: String
  let game: String
  let hours: String
  let art: UIImage?
  let logo: UIImage?
  var note: String = ""
}

private func loadImage(_ url: String?, maxWidth: CGFloat) async -> UIImage? {
  guard let s = url, !s.isEmpty, let u = URL(string: s) else { return nil }
  guard let (data, _) = try? await URLSession.shared.data(from: u) else { return nil }
  // Widgets have a ~30 MB memory budget: a 4K key art decoded in full would
  // get the extension killed. Decode straight to a small thumbnail.
  guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
  let opts: [CFString: Any] = [
    kCGImageSourceCreateThumbnailFromImageAlways: true,
    kCGImageSourceCreateThumbnailWithTransform: true,
    kCGImageSourceShouldCacheImmediately: true,
    kCGImageSourceThumbnailMaxPixelSize: maxWidth,
  ]
  guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
  return UIImage(cgImage: cg)
}

struct PlayProvider: TimelineProvider {
  func placeholder(in context: Context) -> PlayEntry {
    PlayEntry(date: Date(), console: "PlayStation 5", game: "", hours: "", art: nil, logo: nil)
  }

  func getSnapshot(in context: Context, completion: @escaping (PlayEntry) -> Void) {
    Task { completion(await makeEntry()) }
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<PlayEntry>) -> Void) {
    Task {
      let entry = await makeEntry()
      // the app pushes updates; refresh now and then for the key art
      completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(6 * 3600))))
    }
  }

  private func makeEntry() async -> PlayEntry {
    guard let d = await sharedData() else {
      return PlayEntry(date: Date(), console: "PlayStation", game: "", hours: "", art: nil, logo: nil, note: diagnostic())
    }
    let art = await loadImage(d["image"], maxWidth: 800)
    let logo = await loadImage(d["logo"], maxWidth: 300)
    return PlayEntry(
      date: Date(), console: d["console"].flatMap { $0.isEmpty ? nil : $0 } ?? "PlayStation",
      game: d["game"] ?? "", hours: d["hours"] ?? "", art: art, logo: logo)
  }
}

struct PlayWidgetView: View {
  @Environment(\.widgetFamily) var family
  var entry: PlayEntry

  private var small: Bool { family == .systemSmall }

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 5) {
        Circle().fill(Color(red: 0.25, green: 0.55, blue: 1.0)).frame(width: 7, height: 7)
        Text("PulseStream").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
      }
      .padding(.horizontal, 8).padding(.vertical, 4)
      .background(Capsule().fill(.black.opacity(0.35)))
      Spacer(minLength: 0)
      if let logo = entry.logo, !small {
        Image(uiImage: logo).resizable().scaledToFit().frame(maxWidth: 110, maxHeight: 30, alignment: .leading)
      }
      Text(entry.console)
        .font(.system(size: small ? 16 : 20, weight: .bold))
        .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
      if !entry.game.isEmpty {
        Text(small ? entry.game : ([entry.game, entry.hours].filter { !$0.isEmpty }.joined(separator: " · ")))
          .font(.system(size: small ? 11 : 13, weight: .medium))
          .foregroundStyle(.white.opacity(0.8)).lineLimit(1)
      }
      if !entry.note.isEmpty {
        Text(entry.note).font(.system(size: 10, weight: .medium))
          .foregroundStyle(.white.opacity(0.75)).lineLimit(2)
      }
      if small, !entry.hours.isEmpty {
        Text(entry.hours).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.8))
      }
      HStack(spacing: 6) {
        Image(systemName: "play.fill").font(.system(size: 12, weight: .bold))
        Text("Jouer").font(.system(size: 15, weight: .bold))
      }
      .foregroundStyle(.white)
      .frame(maxWidth: small ? .infinity : 170)
      .padding(.vertical, 7)
      .background(Capsule().fill(Color(red: 0.16, green: 0.42, blue: 0.95)))
      .padding(.top, 4)
    }
    .shadow(color: .black.opacity(0.75), radius: 4, x: 0, y: 1)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .widgetURL(URL(string: "pulsestream://play"))
    .containerBackground(for: .widget) {
      ZStack {
        LinearGradient(
          colors: [Color(red: 0.23, green: 0.45, blue: 1.0), Color(red: 0.36, green: 0.18, blue: 0.75)],
          startPoint: .topLeading, endPoint: .bottomTrailing)
        if let art = entry.art {
          Image(uiImage: art).resizable().scaledToFill()
        }
        // Dark behind the text (left and bottom) so it stays readable on any art.
        LinearGradient(
          colors: [.black.opacity(0.1), .black.opacity(0.35), .black.opacity(0.8)],
          startPoint: .top, endPoint: .bottom)
        if !small {
          LinearGradient(
            stops: [.init(color: .black.opacity(0.75), location: 0), .init(color: .black.opacity(0.45), location: 0.5),
                    .init(color: .clear, location: 0.8)],
            startPoint: .leading, endPoint: .trailing)
        }
      }
    }
  }
}

@main
struct PulseStreamWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "PulseStreamWidget", provider: PlayProvider()) { entry in
      PlayWidgetView(entry: entry)
    }
    .configurationDisplayName("PlayStation")
    .description("Votre console et votre dernier jeu : touchez pour jouer.")
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
  }
}
