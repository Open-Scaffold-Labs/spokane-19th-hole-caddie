plugins {
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.kotlin.serialization)
}

kotlin {
    jvmToolchain(21)
}

dependencies {
    implementation(libs.kotlinx.serialization.json)

    testImplementation(libs.junit)
}

tasks.test {
    useJUnit()
    // The parity and drift tests read the repo's shared data and server fixtures.
    systemProperty("repo.root", rootProject.projectDir.parentFile.absolutePath)
}
