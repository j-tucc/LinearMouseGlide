// MIT License
// Copyright (c) 2021-2026 LinearMouse

import Foundation

extension Configuration {
    /// Where the schemes turn Glide on. Gliding also needs the main switch,
    /// `Defaults[.glideEnabled]`.
    enum GlideActivation {
        case everywhere
        /// Only for some apps, devices or displays.
        case somewhere
        /// Nowhere, because `enabled` is `false` for all mice.
        case off
        /// Nowhere, because no scheme says so. Settings copied from LinearMouse
        /// look like this, and so do settings deleted in the device picker.
        case unset
    }

    var glideActivation: GlideActivation {
        let enabledForAllMice = glideEnabledForAllMice
        if enabledForAllMice == true {
            return .everywhere
        }
        if schemes.contains(where: { $0.$scrolling?.$glide?.isEnabled == true }) {
            return .somewhere
        }
        return enabledForAllMice == nil ? .unset : .off
    }

    /// `scrolling.glide.enabled` for any mouse in any app, or `nil` if no scheme sets it.
    var glideEnabledForAllMice: Bool? {
        matchScheme(withDeviceMatcher: DeviceMatcher(category: .mouse)).scrolling.$glide?.enabled
    }
}
