#if canImport(MetricKit)
    import Foundation
    import MetricKit
    import OSLog

    /// The sink MetricKit delivers to — about once a day, and after a crash or a hang.
    ///
    /// The performance budget is written in two numbers MetricKit measures in the field rather than
    /// the lab: cold-launch time (`MXAppLaunchMetric`) and the scroll hitch ratio
    /// (`MXAnimationMetric.scrollHitchTimeRatio`). This is where those numbers come home.
    ///
    /// It logs each payload and does not pretend to do more. The app has no analytics service, so a
    /// subscriber that POSTed somewhere would be inventing a telemetry pipeline the product does not
    /// have. The honest wiring is to hand every payload to the unified log as the JSON MetricKit
    /// itself defines, where a sysdiagnose or Console reads it back with the device and build it came
    /// from — and shipping those numbers off-device later is a follow-up that need not change this
    /// class's shape.
    final class MetricSubscriber: NSObject, MXMetricManagerSubscriber {
        private let log = Logger(
            subsystem: Bundle.main.bundleIdentifier ?? "mymind",
            category: "metrics"
        )

        override init() {
            super.init()
            MXMetricManager.shared.add(self)
        }

        deinit {
            MXMetricManager.shared.remove(self)
        }

        /// Launch, hitch ratio, hang time, memory — the whole daily payload, as MetricKit's own JSON.
        /// Logged rather than transcribed field by field: the budget's two headline numbers are in
        /// here, so is everything the next question will want, and a hand-written extraction would rot
        /// the first time Apple adds a metric to the payload.
        func didReceive(_ payloads: [MXMetricPayload]) {
            for payload in payloads {
                let json = String(decoding: payload.jsonRepresentation(), as: UTF8.self)
                log.info("metric payload \(json, privacy: .public)")
            }
        }

        /// Crashes, hangs, disk-writes, CPU exceptions — the diagnostics MetricKit gathers (iOS 14+).
        /// Logged at error, because each is something that went wrong on a real device no lab run saw.
        func didReceive(_ payloads: [MXDiagnosticPayload]) {
            for payload in payloads {
                let json = String(decoding: payload.jsonRepresentation(), as: UTF8.self)
                log.error("diagnostic payload \(json, privacy: .public)")
            }
        }
    }
#endif
