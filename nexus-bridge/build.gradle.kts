plugins {
    java
    id("com.gradleup.shadow") version "9.2.2"
}

group = "ir.tgmc.nexuscraft"
version = "0.1.0"

repositories {
    mavenCentral()
    maven("https://repo.papermc.io/repository/maven-public/")
}

dependencies {
    compileOnly("io.papermc.paper:paper-api:26.2.build.130-stable")
    implementation("com.google.code.gson:gson:2.13.1")
}

java {
    toolchain.languageVersion.set(JavaLanguageVersion.of(25))
}

tasks.withType<JavaCompile>().configureEach {
    options.encoding = "UTF-8"
    options.release.set(25)
}

tasks.jar { enabled = false }

tasks.shadowJar {
    archiveClassifier.set("")
    relocate("com.google.gson", "ir.tgmc.nexuscraft.bridge.lib.gson")
}

tasks.build {
    dependsOn(tasks.shadowJar)
}
