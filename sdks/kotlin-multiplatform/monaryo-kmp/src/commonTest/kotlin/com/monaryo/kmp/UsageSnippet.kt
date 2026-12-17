package com.monaryo.kmp

import com.monaryo.kmp.Monaryo

// Belgelerdeki hızlı başlangıç örneğinin birebir aynısı; derlenmesi genel API sözleşmesini sınar.
suspend fun setupMonaryo(publicKey: String) {
    Monaryo.configure(apiKey = publicKey)
}
