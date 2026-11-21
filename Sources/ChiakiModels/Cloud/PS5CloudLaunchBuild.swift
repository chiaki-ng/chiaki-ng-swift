/// Whether this build of the app may start PS Cloud launches.
///
/// The `CHIAKI_PS5_CLOUD_LAUNCH` build setting decides it. A build made with `CHIAKI_PS5_CLOUD_LAUNCH=0` lists
/// no title only PS5 cloud streaming plays, so a cross-generation game shows its PS4 version with no switch to
/// the PS5 one, and the PS5 platform chip and the owned PS5 tab are left out; the core refuses PS Cloud
/// launches too. PS Now titles are
/// gated by ``PS4CloudLaunchBuild`` instead, and neither launches without ``CloudBuild``.
public enum PS5CloudLaunchBuild {
    #if CHIAKI_PS5_CLOUD_LAUNCH
        /// ``CloudBuild/included``: this build may start PS Cloud launches when it has cloud streaming.
        public static let included = CloudBuild.included
    #else
        /// `false`: this build refuses PS Cloud launches.
        public static let included = false
    #endif
}
