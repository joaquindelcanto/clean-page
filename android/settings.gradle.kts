// Clean Page for Android. Built by .github/workflows/android.yml (no Gradle wrapper is kept in the repository:
// the workflow installs the Gradle version named there).
pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}
rootProject.name = "CleanPage"
include(":app")
