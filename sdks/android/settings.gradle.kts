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

rootProject.name = "monaryo-android"
include(":monaryo")
// İsteğe bağlı Amazon Appstore desteği; yalnız Amazon'a çıkan uygulama ekler.
include(":monaryo-amazon")
