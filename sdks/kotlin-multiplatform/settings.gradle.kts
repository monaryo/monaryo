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

rootProject.name = "monaryo-kotlin-multiplatform"
include(":monaryo-kmp")

// Android hedefi yerel Monaryo Android SDK'sına (sdks/android, `com.monaryo:monaryo-android`) dayanır. SDK kaynak olarak
// kopyalanmaz; bileşik derlemeyle (composite build) aynı depodaki proje doğrudan kullanılır. Böylece köprü her zaman
// SDK'nın güncel kaynağıyla derlenir ve ayrı bir ayna/sağlama adımı gerekmez.
includeBuild("../android") {
    dependencySubstitution {
        substitute(module("com.monaryo:monaryo-android")).using(project(":monaryo"))
        substitute(module("com.monaryo:monaryo-android-amazon")).using(project(":monaryo-amazon"))
    }
}
