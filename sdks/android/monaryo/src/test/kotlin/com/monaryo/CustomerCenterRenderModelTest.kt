package com.monaryo

import com.monaryo.internal.CustomerCenterActionType
import com.monaryo.internal.CustomerCenterRenderModel
import com.monaryo.internal.CustomerCenterStrings
import com.monaryo.internal.Iso8601
import com.monaryo.internal.SdkLanguage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Locale
import java.util.TimeZone

class CustomerCenterRenderModelTest {

    private val utc = TimeZone.getTimeZone("UTC")
    private val tr = Locale.forLanguageTag("tr-TR")

    private fun date(value: String) = Iso8601.parse(value)

    private fun entitlement(id: String, product: String, store: Store, expires: String?, active: Boolean = true, sandbox: Boolean = false) =
        EntitlementInfo(id, active, product, store, PeriodType.NORMAL, date("2026-12-01T10:00:00Z"), expires?.let(::date),
            willRenew = expires != null, isSandbox = sandbox, billingIssueDetectedAt = null, unsubscribeDetectedAt = null)

    private fun subscription(product: String, store: Store, status: SubscriptionStatus, expires: String?, willRenew: Boolean = true, sandbox: Boolean = false) =
        SubscriptionInfo(product, store, status, PeriodType.NORMAL, date("2026-12-01T10:00:00Z"), date("2026-12-01T10:00:00Z"),
            expires?.let(::date), willRenew, sandbox, 59_990_000, "USD")

    private fun info(
        subscriptions: List<SubscriptionInfo> = emptyList(),
        entitlements: List<EntitlementInfo> = emptyList(),
        managementUrl: String? = null,
    ) = CustomerInfo(
        appUserId = "user_42",
        originalAppUserId = "user_42",
        firstSeenAt = null,
        requestedAt = null,
        managementUrl = managementUrl,
        entitlements = entitlements.associateBy { it.identifier },
        subscriptions = subscriptions,
        nonSubscriptions = emptyList(),
    )

    private fun model(info: CustomerInfo, options: CustomerCenterOptions = CustomerCenterOptions(), locale: Locale = tr) =
        CustomerCenterRenderModel.create(info, options, locale, "com.acme.app", utc)

    @Test
    fun `etkin google aboneligi satir ve play yonetim baglantisiyla gosterilir`() {
        val m = model(
            info(
                subscriptions = listOf(
                    subscription("premium_annual", Store.GOOGLE, SubscriptionStatus.ACTIVE, "2027-12-01T10:00:00Z"),
                    subscription("old_monthly", Store.GOOGLE, SubscriptionStatus.EXPIRED, "2026-01-01T10:00:00Z"),
                    subscription("refunded", Store.GOOGLE, SubscriptionStatus.REVOKED, "2027-01-01T10:00:00Z"),
                ),
                entitlements = listOf(entitlement("premium", "premium_annual:annual-base", Store.GOOGLE, "2027-12-01T10:00:00Z")),
            ),
        )
        assertFalse(m.isEmpty)
        val row = m.rows.single()
        assertEquals("premium_annual", row.title)
        assertEquals("premium", row.entitlements)
        assertEquals("Etkin", row.statusLabel)
        assertTrue(row.dateLine!!.startsWith("Yenilenme: "))
        assertTrue(row.dateLine!!.contains("2027"))
        assertEquals("Google Play", row.storeLabel)
        assertNull(row.badge)
        assertTrue(row.accessibilityLabel.contains("Etkin"))

        assertEquals(
            listOf(CustomerCenterActionType.MANAGE_SUBSCRIPTION, CustomerCenterActionType.RESTORE_PURCHASES),
            m.actions.map { it.type },
        )
        assertEquals(
            "https://play.google.com/store/account/subscriptions?sku=premium_annual&package=com.acme.app",
            m.actions.first().url,
        )
        assertEquals("Aboneliği yönet", m.actions.first().label)
    }

    @Test
    fun `durumlar ve bitis satiri ile test ve sandbox rozetleri`() {
        val m = model(
            info(
                subscriptions = listOf(
                    subscription("a", Store.TEST, SubscriptionStatus.IN_GRACE_PERIOD, "2027-01-01T10:00:00Z", sandbox = true),
                    subscription("b", Store.APPLE, SubscriptionStatus.PAUSED, "2027-01-01T10:00:00Z", willRenew = false, sandbox = true),
                    subscription("c", Store.GOOGLE, SubscriptionStatus.IN_BILLING_RETRY, null),
                ),
            ),
            locale = Locale.US,
        )
        assertEquals(listOf("Payment issue – access continues", "Paused", "Payment issue"), m.rows.map { it.statusLabel })
        assertEquals(listOf("Test", "Sandbox", null), m.rows.map { it.badge })
        assertTrue(m.rows[0].dateLine!!.startsWith("Expires on "))
        assertNull(m.rows[2].dateLine)
        assertEquals("Test Store", m.rows[0].storeLabel)
    }

    @Test
    fun `abonelik yoksa bos durum ve yalniz geri yukleme gosterilir`() {
        val m = model(info(subscriptions = listOf(subscription("x", Store.GOOGLE, SubscriptionStatus.EXPIRED, "2026-01-01T10:00:00Z"))))
        assertTrue(m.isEmpty)
        assertEquals(listOf(CustomerCenterActionType.RESTORE_PURCHASES), m.actions.map { it.type })
        assertEquals("Etkin abonelik yok", m.strings["empty.title"])
    }

    @Test
    fun `aboneligi olmayan omur boyu hak suresiz erisim olarak gosterilir`() {
        val m = model(info(entitlements = listOf(entitlement("pro", "lifetime", Store.GOOGLE, null))))
        val row = m.rows.single()
        assertEquals("lifetime", row.title)
        assertEquals("Süresiz erişim", row.dateLine)
        assertEquals(SubscriptionStatus.ACTIVE, row.status)
    }

    @Test
    fun `apple aboneliginde managementUrl kullanilir, yalniz test store da yonetim gizlenir`() {
        val apple = model(
            info(
                subscriptions = listOf(subscription("com.acme.annual", Store.APPLE, SubscriptionStatus.ACTIVE, "2027-01-01T10:00:00Z")),
                managementUrl = "https://apps.apple.com/account/subscriptions",
            ),
        )
        assertEquals("https://apps.apple.com/account/subscriptions", apple.actions.first().url)
        val test = model(
            info(
                subscriptions = listOf(subscription("p", Store.TEST, SubscriptionStatus.ACTIVE, "2027-01-01T10:00:00Z", sandbox = true)),
                managementUrl = "https://example.com/manage",
            ),
        )
        assertTrue(test.actions.none { it.type == CustomerCenterActionType.MANAGE_SUBSCRIPTION })
    }

    @Test
    fun `destek e-postasi konu satirinda appUserId ile mailto olur, yoksa url kullanilir`() {
        val email = model(info(), CustomerCenterOptions(supportEmail = "destek@acme.com", supportUrl = "https://acme.com/destek"))
        val support = email.actions.last()
        assertEquals(CustomerCenterActionType.CONTACT_SUPPORT, support.type)
        assertEquals("mailto:destek@acme.com?subject=Destek%20talebi%20%28user_42%29", support.url)

        val url = model(info(), CustomerCenterOptions(supportUrl = "https://acme.com/destek"), Locale.US)
        assertEquals("https://acme.com/destek", url.actions.last().url)
        assertEquals("Contact support", url.actions.last().label)

        val none = model(info(), CustomerCenterOptions(supportUrl = "javascript:alert(1)"))
        assertTrue(none.actions.none { it.type == CustomerCenterActionType.CONTACT_SUPPORT })
    }

    @Test
    fun `web aboneliginde magaza adi Web, yonetim adresi yoksa aciklama gosterilir`() {
        for (store in listOf(Store.STRIPE, Store.PADDLE, Store.IYZICO)) {
            val subscriptions = listOf(subscription("premium_monthly", store, SubscriptionStatus.ACTIVE, "2027-12-01T10:00:00Z"))
            val m = model(info(subscriptions))
            assertEquals("Web", m.rows.single().storeLabel)
            assertEquals(listOf(CustomerCenterActionType.RESTORE_PURCHASES), m.actions.map { it.type })
            assertEquals(CustomerCenterStrings.TR["manage.web_notice"], m.webManagementNotice)
            assertEquals(CustomerCenterStrings.EN["manage.web_notice"], model(info(subscriptions), locale = Locale.US).webManagementNotice)

            val managed = model(info(subscriptions, managementUrl = "https://billing.acme.com"))
            assertEquals("https://billing.acme.com", managed.actions.first().url)
            assertNull(managed.webManagementNotice)
        }
        val google = model(info(listOf(subscription("p", Store.GOOGLE, SubscriptionStatus.ACTIVE, "2027-12-01T10:00:00Z"))))
        assertNull(google.webManagementNotice)
        assertNull(google.amazonManagementNotice)
    }

    @Test
    fun `Amazon aboneliginde nereden yonetilecegi yazilir`() {
        val m = model(info(listOf(subscription("gold_monthly", Store.AMAZON, SubscriptionStatus.ACTIVE, "2027-12-01T10:00:00Z"))))
        assertEquals("Amazon Appstore", m.rows.single().storeLabel)
        assertEquals(listOf(CustomerCenterActionType.RESTORE_PURCHASES), m.actions.map { it.type })
        assertEquals(CustomerCenterStrings.TR["manage.amazon_notice"], m.amazonManagementNotice)
        assertNull(m.webManagementNotice)
    }

    @Test
    fun `dil secimi bolge ekini atar, eski kodlari esler, bilinmeyen dili Ingilizceye dusurur`() {
        assertEquals(30, SdkLanguage.SUPPORTED.size)
        SdkLanguage.SUPPORTED.forEach { assertEquals(it, CustomerCenterStrings.languageFor(Locale.forLanguageTag(it))) }
        val expected = mapOf(
            "tr-TR" to "tr", "de-DE" to "de", "pt-BR" to "pt", "zh-Hans-CN" to "zh", "zh-TW" to "zh",
            "nb-NO" to "nb", "no" to "nb", "nn-NO" to "nb", "iw" to "he", "he-IL" to "he", "in" to "id", "sw-KE" to "en",
        )
        expected.forEach { (tag, language) ->
            assertEquals(tag, language, CustomerCenterStrings.languageFor(Locale.forLanguageTag(tag)))
        }
        assertEquals("he", SdkLanguage.match("iw"))
        assertEquals("id", SdkLanguage.match("in"))
    }

    @Test
    fun `metinler gecersiz kilinabilir, kalanlar secilen dildedir`() {
        val m = model(info(), CustomerCenterOptions(strings = mapOf("title" to "Üyeliğim")), Locale.GERMANY)
        assertEquals("Üyeliğim", m.strings["title"])
        assertEquals("Käufe wiederherstellen", m.strings["action.restore"])
    }

    @Test
    fun `butun dillerde ayni anahtarlar, dolu metin ve ayni yer tutucular vardir`() {
        val placeholder = Regex("""\{\w+\}""")
        fun placeholders(text: String) = placeholder.findAll(text).map { it.value }.sorted().toList()
        val english = CustomerCenterStrings.EN
        for (language in SdkLanguage.SUPPORTED) {
            val table = CustomerCenterStrings.table(language)
            assertEquals(language, english.keys, table.keys)
            assertTrue(language, language == "en" || table["action.cancel"] != english["action.cancel"])
            table.forEach { (key, text) ->
                assertTrue("$language.$key", text.isNotBlank())
                assertEquals("$language.$key", placeholders(english.getValue(key)), placeholders(text))
            }
        }
    }
}
