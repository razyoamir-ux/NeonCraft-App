plugins {
    java
    id("com.gradleup.shadow") version "9.2.2"
}

group = "ir.tgmc.nexuscraft"
version = "0.5.0"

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

// The shared secret is supplied locally in the server's config.yml.
// Never embed it in a downloadable plugin JAR or commit it to source control.
// The placeholder in bridge-secret.txt intentionally triggers config fallback.

tasks.jar { enabled = false }

tasks.shadowJar {
    archiveClassifier.set("")
    relocate("com.google.gson", "ir.tgmc.nexuscraft.bridge.lib.gson")
}

tasks.build {
    dependsOn(tasks.shadowJar)
}
