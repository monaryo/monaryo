package com.monaryo.internal

import com.monaryo.CustomerCenterOptions
import com.monaryo.CustomerInfo
import com.monaryo.Store
import com.monaryo.SubscriptionStatus
import java.net.URLEncoder
import java.text.DateFormat
import java.util.Locale
import java.util.TimeZone

/**
 * Customer Center metinleri. Cihaz dilinin (ya da [CustomerCenterOptions.localeOverride]) tablosu, SDK'da yoksa
 * İngilizce kullanılır; [CustomerCenterOptions.strings] ile anahtar bazında geçersiz kılınır. Türkçe ve İngilizce
 * buradadır, öteki diller [CustomerCenterTranslations] içinde üretilir.
 * `{date}` ve `{appUserId}` yer tutucuları çizimde doldurulur.
 */
internal class CustomerCenterStrings private constructor(private val values: Map<String, String>) {

    operator fun get(key: String): String = values[key] ?: EN[key].orEmpty()

    fun format(key: String, placeholder: String, value: String): String = get(key).replace("{$placeholder}", value)

    companion object {
        /** Seçilen dil kodu; SDK'da metni olmayan dilde `en`. */
        fun languageFor(locale: Locale): String = SdkLanguage.match(locale.language) ?: SdkLanguage.FALLBACK

        /** Dilin SDK metinleri. */
        fun table(language: String): Map<String, String> =
            if (language == "tr") TR else CustomerCenterTranslations.table(language) ?: EN

        fun create(locale: Locale, overrides: Map<String, String>): CustomerCenterStrings {
            return CustomerCenterStrings(table(languageFor(locale)) + overrides)
        }

        val EN: Map<String, String> = mapOf(
            "title" to "Subscription",
            "loading" to "Loading",
            "error.title" to "Something went wrong",
            "error.message" to "Your subscription details could not be loaded. Please check your connection and try again.",
            "retry" to "Try again",
            "close" to "Close",
            "section.subscriptions" to "Active subscriptions",
            "empty.title" to "No active subscription",
            "empty.message" to "You don’t have an active subscription. If you purchased one before, restore your purchases.",
            "status.active" to "Active",
            "status.in_grace_period" to "Payment issue – access continues",
            "status.in_billing_retry" to "Payment issue",
            "status.paused" to "Paused",
            "status.expired" to "Expired",
            "status.revoked" to "Refunded",
            "status.unknown" to "Unknown",
            "renews" to "Renews on {date}",
            "expires" to "Expires on {date}",
            "no_expiration" to "Lifetime access",
            "store.apple" to "App Store",
            "store.google" to "Google Play",
            "store.amazon" to "Amazon Appstore",
            "store.stripe" to "Web",
            "store.paddle" to "Web",
            "store.iyzico" to "Web",
            "store.test" to "Test Store",
            "store.unknown" to "Other",
            "badge.sandbox" to "Sandbox",
            "badge.test" to "Test",
            "manage.web_notice" to
                "This subscription was purchased on the web. To cancel it or change your card, use your account on the website or contact support.",
            "manage.amazon_notice" to
                "This subscription was purchased from the Amazon Appstore. To change or cancel it, open the subscriptions section of the Amazon Appstore or your Amazon account.",
            "action.manage" to "Manage subscription",
            "action.restore" to "Restore purchases",
            "action.support" to "Contact support",
            "restore.success" to "Your purchases have been restored.",
            "restore.none" to "No active purchases were found to restore.",
            "restore.failed" to "Purchases could not be restored. Please try again.",
            "support.subject" to "Support request ({appUserId})",
            "action.refund" to "Request a refund",
            "action.cancel" to "Cancel subscription",
            "flow.cancel.title" to "Why do you want to cancel?",
            "flow.refund.title" to "Why do you want a refund?",
            "flow.cancel.continue" to "Continue to cancel",
            "flow.refund.continue" to "Continue to refund",
            "flow.back" to "Back",
            "flow.next" to "Next",
            "flow.comment" to "Anything to add? (optional)",
            "flow.offer.applied" to "The offer has been applied to your subscription.",
            "flow.offer.pending" to "The purchase is waiting for approval.",
            "flow.offer.failed" to "The offer couldn’t be applied. You can try again or continue.",
            "flow.plan.changed" to "Your plan change has been received.",
            "flow.access.granted" to "Extra access has been added to your account.",
            "reason.cancel.too_expensive" to "Too expensive",
            "reason.cancel.not_using" to "I don’t use it enough",
            "reason.cancel.missing_features" to "Missing a feature I need",
            "reason.cancel.technical_issues" to "Technical issues",
            "reason.cancel.found_alternative" to "Found another app",
            "reason.cancel.temporary" to "I only needed it for a while",
            "reason.cancel.other" to "Another reason",
            "reason.refund.accidental_purchase" to "I bought it by accident",
            "reason.refund.not_as_expected" to "Not what I expected",
            "reason.refund.technical_issues" to "Technical issues",
            "reason.refund.forgot_to_cancel" to "I forgot to cancel",
            "reason.refund.other" to "Another reason",
            "offer.google_offer.title" to "We have an offer for you",
            "offer.google_offer.message" to "You can keep your subscription at a discounted price.",
            "offer.google_offer.button" to "Use offer",
            "offer.pause.title" to "Want to take a break?",
            "offer.pause.message" to "You can pause your subscription for a while instead of cancelling.",
            "offer.pause.button" to "Pause subscription",
            "offer.switch_plan.title" to "There is a plan that may fit better",
            "offer.switch_plan.message" to "You can switch to another plan instead of cancelling.",
            "offer.switch_plan.button" to "Switch plan",
            "offer.support.title" to "We can help",
            "offer.support.message" to "Tell us what went wrong and we will do our best to fix it.",
            "offer.support.button" to "Contact support",
            "offer.message.title" to "Good to know",
            "offer.promotional_access.title" to "Let us give you extra time",
            "offer.promotional_access.message" to "You can get free extra access instead of a refund.",
            "offer.promotional_access.button" to "Get extra time",
        )

        val TR: Map<String, String> = mapOf(
            "title" to "Abonelik",
            "loading" to "Yükleniyor",
            "error.title" to "Bir sorun oluştu",
            "error.message" to "Abonelik bilgileri yüklenemedi. Bağlantınızı denetleyip tekrar deneyin.",
            "retry" to "Tekrar dene",
            "close" to "Kapat",
            "section.subscriptions" to "Etkin abonelikler",
            "empty.title" to "Etkin abonelik yok",
            "empty.message" to "Etkin bir aboneliğiniz bulunmuyor. Daha önce satın aldıysanız satın alımlarınızı geri yükleyin.",
            "status.active" to "Etkin",
            "status.in_grace_period" to "Ödeme sorunu – erişim sürüyor",
            "status.in_billing_retry" to "Ödeme sorunu",
            "status.paused" to "Duraklatıldı",
            "status.expired" to "Süresi doldu",
            "status.revoked" to "İade edildi",
            "status.unknown" to "Bilinmiyor",
            "renews" to "Yenilenme: {date}",
            "expires" to "Bitiş: {date}",
            "no_expiration" to "Süresiz erişim",
            "store.apple" to "App Store",
            "store.google" to "Google Play",
            "store.amazon" to "Amazon Appstore",
            "store.stripe" to "Web",
            "store.paddle" to "Web",
            "store.iyzico" to "Web",
            "store.test" to "Test Store",
            "store.unknown" to "Diğer",
            "badge.sandbox" to "Sandbox",
            "badge.test" to "Test",
            "manage.web_notice" to
                "Bu abonelik web üzerinden satın alındı. İptal etmek ya da kartınızı değiştirmek için web sitesindeki hesabınızı kullanın veya destekle iletişime geçin.",
            "manage.amazon_notice" to
                "Bu abonelik Amazon Appstore'dan satın alındı. Değiştirmek ya da iptal etmek için Amazon Appstore'un veya Amazon hesabınızın abonelikler bölümünü açın.",
            "action.manage" to "Aboneliği yönet",
            "action.restore" to "Satın alımları geri yükle",
            "action.support" to "Destekle iletişime geç",
            "restore.success" to "Satın alımlarınız geri yüklendi.",
            "restore.none" to "Geri yüklenecek etkin satın alma bulunamadı.",
            "restore.failed" to "Satın alımlar geri yüklenemedi. Lütfen tekrar deneyin.",
            "support.subject" to "Destek talebi ({appUserId})",
            "action.refund" to "İade iste",
            "action.cancel" to "Aboneliği iptal et",
            "flow.cancel.title" to "Neden iptal etmek istiyorsunuz?",
            "flow.refund.title" to "Neden iade istiyorsunuz?",
            "flow.cancel.continue" to "İptal etmeye devam et",
            "flow.refund.continue" to "İade istemeye devam et",
            "flow.back" to "Geri",
            "flow.next" to "İleri",
            "flow.comment" to "Eklemek istediğiniz bir şey var mı? (isteğe bağlı)",
            "flow.offer.applied" to "Teklif aboneliğinize uygulandı.",
            "flow.offer.pending" to "Satın alma onay bekliyor.",
            "flow.offer.failed" to "Teklif uygulanamadı. Yeniden deneyebilir ya da devam edebilirsiniz.",
            "flow.plan.changed" to "Plan değişikliğiniz alındı.",
            "flow.access.granted" to "Hesabınıza ek süre tanımlandı.",
            "reason.cancel.too_expensive" to "Çok pahalı",
            "reason.cancel.not_using" to "Yeterince kullanmıyorum",
            "reason.cancel.missing_features" to "Aradığım özellik yok",
            "reason.cancel.technical_issues" to "Teknik sorun yaşıyorum",
            "reason.cancel.found_alternative" to "Başka bir uygulama buldum",
            "reason.cancel.temporary" to "Yalnız kısa süre lazımdı",
            "reason.cancel.other" to "Başka bir neden",
            "reason.refund.accidental_purchase" to "Yanlışlıkla satın aldım",
            "reason.refund.not_as_expected" to "Beklediğim gibi değil",
            "reason.refund.technical_issues" to "Teknik sorun yaşıyorum",
            "reason.refund.forgot_to_cancel" to "İptal etmeyi unuttum",
            "reason.refund.other" to "Başka bir neden",
            "offer.google_offer.title" to "Size özel bir teklifimiz var",
            "offer.google_offer.message" to "Aboneliğinize indirimli fiyatla devam edebilirsiniz.",
            "offer.google_offer.button" to "Teklifi kullan",
            "offer.pause.title" to "Ara vermek ister misiniz?",
            "offer.pause.message" to "Aboneliğinizi iptal etmek yerine bir süre duraklatabilirsiniz.",
            "offer.pause.button" to "Duraklatmayı aç",
            "offer.switch_plan.title" to "Daha uygun bir plan var",
            "offer.switch_plan.message" to "İptal etmek yerine başka bir plana geçebilirsiniz.",
            "offer.switch_plan.button" to "Planı değiştir",
            "offer.support.title" to "Yardımcı olabiliriz",
            "offer.support.message" to "Yaşadığınız sorunu bize yazın, çözmek için elimizden geleni yapalım.",
            "offer.support.button" to "Desteğe yaz",
            "offer.message.title" to "Bilmenizi isteriz",
            "offer.promotional_access.title" to "Size ek süre verelim",
            "offer.promotional_access.message" to "İade yerine ücretsiz ek erişim alabilirsiniz.",
            "offer.promotional_access.button" to "Ek süreyi al",
        )
    }
}

/**
 * Customer Center eylemleri. [CANCEL_SUBSCRIPTION] ve [REQUEST_REFUND] yalnız konsolda ilgili akış açıksa gösterilir
 * (sözleşme 3.14). Play iade isteğini uygulamaya açmadığından iade Google'ın destek sayfasında yapılır.
 */
internal enum class CustomerCenterActionType { MANAGE_SUBSCRIPTION, CANCEL_SUBSCRIPTION, RESTORE_PURCHASES, REQUEST_REFUND, CONTACT_SUPPORT }

internal data class CustomerCenterAction(
    val type: CustomerCenterActionType,
    val label: String,
    /** Açılacak adres (yönetim, iade ya da `mailto:`/destek adresi); geri yüklemede `null`. */
    val url: String?,
    /** İptal ve iade akışının konusu olan satın alım. */
    val target: CustomerCenterTarget? = null,
)

/** Bir abonelik ya da süresiz hak satırı. */
internal data class CustomerCenterRow(
    val productId: String,
    val title: String,
    /** Bu ürünün açtığı haklar (virgülle). */
    val entitlements: String?,
    val status: SubscriptionStatus,
    val statusLabel: String,
    /** Yenilenme / bitiş tarihi satırı (cihaz yerelinde biçimli); bilinmiyorsa `null`. */
    val dateLine: String?,
    val store: Store,
    val storeLabel: String,
    /** `Test` ya da `Sandbox` rozeti; üretim satın almasında `null`. */
    val badge: String?,
) {
    /** Ekran okuyucu için satırın tek parça açıklaması. */
    val accessibilityLabel: String
        get() = listOfNotNull(title, statusLabel, dateLine, storeLabel, badge).joinToString(", ")
}

/**
 * Customer Center'ın saf (Android/Compose gerektirmeyen) çizim modeli: hangi satırların ve eylemlerin
 * gösterileceği ve tüm etiketler burada hesaplanır.
 */
internal data class CustomerCenterRenderModel(
    val strings: CustomerCenterStrings,
    val rows: List<CustomerCenterRow>,
    val actions: List<CustomerCenterAction>,
    /** Etkin web aboneliği varsa ve yönetim adresi yoksa, nereden yönetileceğini anlatan metin (sözleşme 3.11). */
    val webManagementNotice: String? = null,
    /** Etkin Amazon aboneliği varsa nereden yönetileceği; Amazon uygulamaya yönetim bağlantısı vermez (sözleşme 3.12). */
    val amazonManagementNotice: String? = null,
    /** Akış ayarının okunacağı satın alım: yenilenen ve buradan yönetilebilen abonelik, yoksa iadesi istenebilecek Google satın alımı. */
    val centerTarget: CustomerCenterTarget? = null,
) {
    val isEmpty: Boolean get() = rows.isEmpty()

    companion object {
        private const val PLAY_SUBSCRIPTIONS_URL = "https://play.google.com/store/account/subscriptions"

        /** Google'ın "Google Play'de iade isteme" sayfası; isteği başlatan düğme buradadır. */
        const val PLAY_REFUND_URL = "https://support.google.com/googleplay/answer/15574897"
        private val HIDDEN_STATUSES = setOf(SubscriptionStatus.EXPIRED, SubscriptionStatus.REVOKED)

        /**
         * @param packageName Uygulama paket adı (Play abonelik yönetimi bağlantısı için).
         */
        fun create(
            info: CustomerInfo,
            options: CustomerCenterOptions,
            locale: Locale,
            packageName: String?,
            timeZone: TimeZone = TimeZone.getDefault(),
            config: CustomerCenterConfig? = null,
        ): CustomerCenterRenderModel {
            val strings = CustomerCenterStrings.create(locale, options.strings)
            val dateFormat = DateFormat.getDateInstance(DateFormat.MEDIUM, locale).apply { this.timeZone = timeZone }
            val entitlementsByProduct = info.entitlements.values.groupBy { it.productId.substringBefore(':') }

            // Süresi dolmuş ve iade edilmiş abonelikler erişim vermediği için gösterilmez.
            val subscriptionRows = info.subscriptions
                .filter { it.status !in HIDDEN_STATUSES }
                .map { sub ->
                    val date = sub.expiresAt?.let(dateFormat::format)
                    val dateLine = when {
                        date == null -> null
                        sub.willRenew && sub.status == SubscriptionStatus.ACTIVE -> strings.format("renews", "date", date)
                        else -> strings.format("expires", "date", date)
                    }
                    row(sub.productId, sub.status, dateLine, sub.store, sub.isSandbox, entitlementsByProduct, strings)
                }
            val shownProducts = subscriptionRows.map { it.productId.substringBefore(':') }.toSet()
            // Abonelik listesinde karşılığı olmayan etkin haklar (örn. ömür boyu ürün) ayrıca gösterilir.
            val entitlementRows = info.entitlements.values
                .filter { it.isActive && it.productId.substringBefore(':') !in shownProducts }
                .distinctBy { it.productId }
                .map { e ->
                    val date = e.expiresAt?.let(dateFormat::format)
                    val dateLine = when {
                        date == null -> strings["no_expiration"]
                        e.willRenew -> strings.format("renews", "date", date)
                        else -> strings.format("expires", "date", date)
                    }
                    row(e.productId, SubscriptionStatus.ACTIVE, dateLine, e.store, e.isSandbox, entitlementsByProduct, strings)
                }
            val rows = subscriptionRows + entitlementRows

            val cancel = cancelAction(info, rows, packageName, strings)
            val refund = refundAction(info, rows, strings)
            val actions = buildList {
                manageUrl(info, rows, packageName)?.let {
                    add(CustomerCenterAction(CustomerCenterActionType.MANAGE_SUBSCRIPTION, strings["action.manage"], it))
                }
                if (config?.cancel != null && cancel != null) add(cancel)
                add(CustomerCenterAction(CustomerCenterActionType.RESTORE_PURCHASES, strings["action.restore"], null))
                if (config?.refund != null && refund != null) add(refund)
                supportUrl(options, info.appUserId, strings)?.let {
                    add(CustomerCenterAction(CustomerCenterActionType.CONTACT_SUPPORT, strings["action.support"], it))
                }
            }
            // Play yönetim sayfası web aboneliğini göstermez; yalnız web aboneliği olan kullanıcıya yol gösterilir.
            val canManage = actions.any { it.type == CustomerCenterActionType.MANAGE_SUBSCRIPTION }
            val hasWebSubscription = subscriptionRows.any { it.store.isWeb }
            val webNotice = if (hasWebSubscription && !canManage) strings["manage.web_notice"] else null
            val amazonNotice = if (subscriptionRows.any { it.store == Store.AMAZON }) strings["manage.amazon_notice"] else null
            return CustomerCenterRenderModel(strings, rows, actions, webNotice, amazonNotice, (cancel ?: refund)?.target)
        }

        /** Önce Google aboneliği seçilir; ötekiler yalnız sunucunun yönetim adresi onlara aitse (tek mağaza) iptal edilir. */
        private fun cancelAction(
            info: CustomerInfo,
            rows: List<CustomerCenterRow>,
            packageName: String?,
            strings: CustomerCenterStrings,
        ): CustomerCenterAction? {
            val renewing = info.subscriptions.filter { it.willRenew && it.status !in HIDDEN_STATUSES && it.store != Store.TEST }
            val sub = renewing.firstOrNull { it.store == Store.GOOGLE } ?: renewing.firstOrNull() ?: return null
            if (sub.store != Store.GOOGLE && rows.any { it.store != sub.store }) return null
            val url = manageUrl(info, rows.filter { it.productId == sub.productId && it.store == sub.store }, packageName) ?: return null
            return CustomerCenterAction(
                CustomerCenterActionType.CANCEL_SUBSCRIPTION,
                strings["action.cancel"],
                url,
                CustomerCenterTarget(sub.productId, sub.store.value),
            )
        }

        private fun refundAction(info: CustomerInfo, rows: List<CustomerCenterRow>, strings: CustomerCenterStrings): CustomerCenterAction? {
            val google = rows.filter { it.store == Store.GOOGLE }
            val renewing = info.subscriptions.filter { it.willRenew && it.store == Store.GOOGLE }.map { it.productId }.toSet()
            val row = google.firstOrNull { it.productId in renewing } ?: google.firstOrNull() ?: return null
            return CustomerCenterAction(
                CustomerCenterActionType.REQUEST_REFUND,
                strings["action.refund"],
                PLAY_REFUND_URL,
                CustomerCenterTarget(row.productId, row.store.value),
            )
        }

        private fun row(
            productId: String,
            status: SubscriptionStatus,
            dateLine: String?,
            store: Store,
            isSandbox: Boolean,
            entitlementsByProduct: Map<String, List<com.monaryo.EntitlementInfo>>,
            strings: CustomerCenterStrings,
        ) = CustomerCenterRow(
            productId = productId,
            title = productId,
            entitlements = entitlementsByProduct[productId.substringBefore(':')]
                ?.map { it.identifier }?.distinct()?.joinToString(", ")?.takeIf { it.isNotEmpty() },
            status = status,
            statusLabel = strings["status.${status.value}"],
            dateLine = dateLine,
            store = store,
            storeLabel = strings["store.${store.value}"],
            badge = when {
                store == Store.TEST -> strings["badge.test"]
                isSandbox -> strings["badge.sandbox"]
                else -> null
            },
        )

        /**
         * Abonelik yönetimi adresi: Google Play aboneliği varsa Play abonelik sayfası (`sku` + `package`), yoksa
         * sunucunun `managementUrl` değeri. Test Store aboneliklerinde yönetim yoktur.
         */
        fun manageUrl(info: CustomerInfo, rows: List<CustomerCenterRow>, packageName: String?): String? {
            val google = rows.firstOrNull { it.store == Store.GOOGLE }
            if (google != null) {
                val sku = google.productId.substringBefore(':')
                return if (packageName.isNullOrBlank()) {
                    PLAY_SUBSCRIPTIONS_URL
                } else {
                    "$PLAY_SUBSCRIPTIONS_URL?sku=${encode(sku)}&package=${encode(packageName)}"
                }
            }
            if (rows.none { it.store != Store.TEST }) return null
            return info.managementUrl?.takeIf { it.startsWith("https://") || it.startsWith("http://") }
        }

        /** Akıştan sonra açılacak mağaza adresi; abonelik bu sırada değiştiyse genel yönetim adresi. */
        fun storeUrl(
            info: CustomerInfo,
            type: CustomerCenterActionType,
            options: CustomerCenterOptions,
            locale: Locale,
            packageName: String?,
        ): String? {
            val strings = CustomerCenterStrings.create(locale, options.strings)
            val rows = create(info, options, locale, packageName).rows
            val action = when (type) {
                CustomerCenterActionType.CANCEL_SUBSCRIPTION -> cancelAction(info, rows, packageName, strings)
                CustomerCenterActionType.REQUEST_REFUND -> refundAction(info, rows, strings)
                else -> null
            }
            return action?.url ?: manageUrl(info, rows, packageName)
        }

        /** Konsoldaki destek adresi; yoksa uygulamanın seçeneklerde verdiği. */
        fun supportUrl(
            options: CustomerCenterOptions,
            config: CustomerCenterConfig?,
            appUserId: String,
            strings: CustomerCenterStrings,
        ): String? {
            val fromConsole = !config?.supportEmail.isNullOrEmpty() || !config?.supportUrl.isNullOrEmpty()
            val merged = if (fromConsole) options.copy(supportEmail = config?.supportEmail, supportUrl = config?.supportUrl) else options
            return supportUrl(merged, appUserId, strings)
        }

        /** Destek adresi: e-posta varsa konu satırında `appUserId` bulunan `mailto:`, yoksa destek URL'si. */
        fun supportUrl(options: CustomerCenterOptions, appUserId: String, strings: CustomerCenterStrings): String? {
            options.supportEmail?.trim()?.takeIf { it.isNotEmpty() }?.let { email ->
                val subject = strings.format("support.subject", "appUserId", appUserId)
                return "mailto:$email?subject=${encode(subject)}"
            }
            return options.supportUrl?.trim()?.takeIf { it.startsWith("https://") || it.startsWith("http://") }
        }

        private fun encode(value: String): String = URLEncoder.encode(value, "UTF-8").replace("+", "%20")
    }
}
