import Darwin

enum SystemClock {
    private static let scale: Double = {
        var info = mach_timebase_info_data_t(); mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom) / 1_000_000_000
    }()
    /// Both are monotonic; only continuous time includes system sleep.
    static var continuous: Double { Double(mach_continuous_time()) * scale }
    static var awake: Double { Double(mach_absolute_time()) * scale }
}
