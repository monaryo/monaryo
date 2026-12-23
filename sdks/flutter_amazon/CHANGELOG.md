# Değişiklik günlüğü

Biçim [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) kurallarına, sürümler
[Semantic Versioning](https://semver.org/spec/v2.0.0.html) kurallarına uyar.

## [1.5.0] - 2026-12-23

### Changed

- `monaryo_flutter` 1.5.0 gerektirir.

## [1.4.2] - 2026-12-19

### Changed

- Sürüm diğer SDK'larla 1.4.2'ye eşitlendi; API değişmedi.

## [1.4.1] - 2026-12-19

### Changed

- Sürüm `monaryo_flutter` 1.4.1 ile eşitlendi; API değişmedi. README'deki eksik `import` satırı eklendi.

## [1.4.0] - 2026-12-17

### Added

- Satın alma hata nedenleri (sözleşme 7.5): Amazon hataları `MonaryoException.failureReason` ve ham durum adıyla `storeCode`
  taşır (`FAILED` → `cancelled`, `PENDING` → `pending`, `INVALID_SKU` → `product_not_available`, `ALREADY_PURCHASED` →
  `product_already_owned`, ötekiler `store_problem`). Var olan `code` değerleri değişmedi.
- Satın alma denemesi olayları (sözleşme 3.6.1) `store: amazon` ile gönderilir; gönderimi `monaryo_flutter` 1.4.0 yapar.

## [1.3.0] - 2026-12-14

### Changed

- Sürüm `monaryo_flutter` 1.3.0 ile eşitlendi; API değişmedi.

## [1.2.0] - 2026-12-14

### Added

- İlk sürüm: `monaryo_flutter` için Amazon Appstore mağaza katmanı (`AmazonAppstore`), Amazon Appstore SDK 3.0.9.
