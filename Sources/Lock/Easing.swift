import Foundation

/// Small curve helpers shared by the styles' per-frame animations.
///
/// Styles redraw every frame from the playback clock, so their motion is computed from time rather
/// than handed to SwiftUI's animation system. These curves give that motion its feel.
enum Easing {
    /// 0 below 0, 1 above 1, an S-curve in between.
    static func smoothstep(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// A fast start that glides to rest: 0 below 0, 1 above 1.
    static func easeOut(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return 1 - pow(1 - t, 3)
    }

    /// Rises from 0 to 1 and back to 0 as `x` goes from 0 to 1; 0 outside that range.
    static func bump(_ x: Double) -> Double {
        guard (0...1).contains(x) else { return 0 }
        return sin(.pi * x)
    }

    /// A damped spring settling from 0 to 1, `t` seconds after it was released.
    ///
    /// Matches SwiftUI's `.spring(duration:bounce:)`: `response` is the duration, and a lower
    /// `damping` overshoots more (1 never overshoots).
    static func spring(_ t: Double, response: Double = 0.5, damping: Double = 0.75) -> Double {
        guard t > 0 else { return 0 }
        let omega = 2 * .pi / response
        if damping >= 1 {
            return 1 - exp(-omega * t) * (1 + omega * t)
        }
        let damped = omega * sqrt(1 - damping * damping)
        let decay = exp(-damping * omega * t)
        return 1 - decay * (cos(damped * t) + damping * omega / damped * sin(damped * t))
    }

    /// A little shake that dies away: starts at 0, swings either side, settles back to 0.
    static func wobble(_ t: Double, frequency: Double = 2.4, decay: Double = 5) -> Double {
        guard t > 0 else { return 0 }
        return exp(-decay * t) * sin(2 * .pi * frequency * t)
    }

    /// A stable pseudo-random number in `0..<1` for the given inputs, so layouts look random
    /// but don't jump around between frames.
    static func noise(_ a: Int, _ b: Int, salt: Int = 0) -> Double {
        var hash = UInt64(truncatingIfNeeded: a &* 73_856_093 ^ b &* 19_349_663 ^ salt &* 83_492_791)
        hash ^= hash >> 33
        hash &*= 0xFF51_AFD7_ED55_8CCD
        hash ^= hash >> 33
        return Double(hash % 10_000) / 10_000
    }
}
