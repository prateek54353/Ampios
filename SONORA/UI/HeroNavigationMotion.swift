import SwiftUI

private struct HeroNavigationNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    var heroNavigationNamespace: Namespace.ID? {
        get { self[HeroNavigationNamespaceKey.self] }
        set { self[HeroNavigationNamespaceKey.self] = newValue }
    }
}

private struct HeroNavigationSourceModifier: ViewModifier {
    let id: String?
    @Environment(\.heroNavigationNamespace) private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *), !reduceMotion, let id, let namespace {
            content.matchedTransitionSource(id: id, in: namespace)
        } else {
            content
        }
    }
}

private struct HeroNavigationDestinationModifier: ViewModifier {
    let id: String?
    let namespace: Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *), !reduceMotion, let id {
            content.navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            content
        }
    }
}

extension View {
    func heroNavigationSource(_ id: String?) -> some View {
        modifier(HeroNavigationSourceModifier(id: id))
    }

    func heroNavigationDestination(_ id: String?, in namespace: Namespace.ID) -> some View {
        modifier(HeroNavigationDestinationModifier(id: id, namespace: namespace))
    }
}

extension Route {
    var heroNavigationID: String? {
        switch self {
        case .album(let id): "album.\(id)"
        case .artist(let id): "artist.\(id)"
        case .playlist(let id): "playlist.\(id)"
        default: nil
        }
    }
}
