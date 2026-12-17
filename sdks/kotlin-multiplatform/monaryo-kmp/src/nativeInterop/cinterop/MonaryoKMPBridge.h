// Monaryo Kotlin Multiplatform iOS köprüsünün C arayüzü.
//
// Simgeler ios-bridge/Sources/MonaryoKMPBridge/MonaryoKMPChannel.swift içinde `@_cdecl` ile tanımlanır ve
// tüketici uygulamanın bağlama aşamasında MonaryoKMPBridge Swift paketinden gelir. Protokol:
// her çağrı (requestId, method, argsJson) olarak gider; sonuç (requestId, success, json) olarak geri çağrıyla döner.
// Başarılı yük {"value": metin | bool | null}, hata yükü {code, message, status, traceId, detail, fields, failureReason,
// storeCode} biçimindedir.
#ifndef MONARYO_KMP_BRIDGE_H
#define MONARYO_KMP_BRIDGE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Sonuç geri çağrısı. `json` işaretçisi yalnız çağrı süresince geçerlidir.
typedef void (*MonaryoKMPResultCallback)(int32_t requestId, int32_t success, const char *json);
/// Olay geri çağrısı: CustomerInfo değişikliğinde JSON, akışın bildirim izni isteğinde istek kimliği, App Store'dan
/// başlatılan satın almada {productIdentifier, winBackOfferIdentifier} JSON'u taşır. İşaretçi yalnız çağrı süresince geçerlidir.
typedef void (*MonaryoKMPEventCallback)(const char *json);

/// Geri çağrıları kaydeder; herhangi bir iş parçacığından çağrılabilirler.
void monaryo_kmp_set_callbacks(MonaryoKMPResultCallback result, MonaryoKMPEventCallback event);
/// Açık akışın bildirim izni isteklerini alacak geri çağrıyı kaydeder (istek kimliğiyle çağrılır); yanıt
/// `resolveFlowNotifications` köprü çağrısıyla verilir. NULL kaydı kaldırır: akış izni beklemeden sürer.
void monaryo_kmp_set_flow_notifications_callback(MonaryoKMPEventCallback callback);
/// App Store'dan başlatılan satın almaları (PurchaseIntent) alacak geri çağrıyı kaydeder. Yapılandırma
/// `handlesPurchaseIntents` ile yapıldıysa köprü niyeti saklar, satın almayı erteler ve bu geri çağrıyı çağırır; satın alma
/// `purchaseIntent` köprü çağrısıyla (`productIdentifier`) başlatılır. NULL kaydı kaldırır.
void monaryo_kmp_set_purchase_intent_callback(MonaryoKMPEventCallback callback);
/// Bir köprü çağrısı başlatır; metinler çağrı içinde kopyalanır.
void monaryo_kmp_invoke(int32_t requestId, const char *method, const char *argsJson);

#ifdef __cplusplus
}
#endif

#endif
