plugins {
    java
    id("com.gradleup.shadow") version "9.2.2"
}

group = "ir.tgmc.nexuscraft"
version = "0.4.1"

repositories {
    mavenCentral()
    maven("https://repo.papermc.io/repository/maven-public/")
}

dependencies {
    compileOnly("io.papermc.paper:paper-api:26.2.build.130-stable")
    compileOnly("net.luckperms:api:5.5")
    implementation("com.google.code.gson:gson:2.13.1")
}

java {
    toolchain.languageVersion.set(JavaLanguageVersion.of(25))
}

tasks.withType<JavaCompile>().configureEach {
    options.encoding = "UTF-8"
    options.release.set(25)
}

// The bridge secret is injected only by CI at build time; it is never committed.
val bridgeBuildSecret = providers.environmentVariable("NEXUS_BUILD_SECRET").orNull
    ?.takeIf { it.length >= 32 }
    ?: error("NEXUS_BUILD_SECRET must be configured as a GitHub Actions secret (at least 32 characters).")

tasks.processResources {
    filesMatching("bridge-secret.txt") {
        filter { line -> line.replace("@NEXUS_BUILD_SECRET@", bridgeBuildSecret) }
    }
}

tasks.jar { enabled = false }

tasks.shadowJar {
    archiveClassifier.set("")
    relocate("com.google.gson", "ir.tgmc.nexuscraft.bridge.lib.gson")
}

tasks.build {
    dependsOn(tasks.shadowJar)
}
