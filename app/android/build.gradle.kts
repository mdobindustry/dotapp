// Optional: set MDOB_MAVEN_MIRROR (e.g. https://maven-central.storage-download.googleapis.com/maven2/)
// to resolve Maven Central artifacts from a mirror when Maven Central rate-limits the build host.
val mavenMirror: String? = System.getenv("MDOB_MAVEN_MIRROR")

allprojects {
    if (mavenMirror != null) {
        buildscript.repositories.maven { url = uri(mavenMirror) }
    }
    repositories {
        if (mavenMirror != null) maven { url = uri(mavenMirror) }
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
