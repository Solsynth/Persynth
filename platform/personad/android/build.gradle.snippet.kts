// Merge into android/app/build.gradle.kts after building the AAR with
// LightBeam's `scripts/build-personad-mobile.sh android`.
//
// Copy the generated AAR to android/app/libs/personadmobile.aar.
// The AAR is architecture-specific; build one per Flutter target ABI or use
// the fat AAR produced by gomobile bind.

dependencies {
    implementation(files("libs/personadmobile.aar"))

    // Health Connect prototype provider.
    implementation("androidx.health.connect:connect-client:1.1.0-alpha07")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1")
    implementation("androidx.activity:activity-ktx:1.9.3")

    // The Health Connect example also needs Java 8+ desugaring in
    // compileOptions; the Flutter template already uses Java 17 source/target,
    // which is enough for the APIs used by the prototype. Check the current
    // Health Connect README for the newest client version before release.
}
