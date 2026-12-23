# Changelog

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.5.0] - 2026-12-23

### Changed

- Requires `monaryo_flutter` 1.5.0.

## [1.4.2] - 2026-12-19

### Changed

- Version aligned with the other SDKs at 1.4.2; the API is unchanged.

## [1.4.1] - 2026-12-19

### Changed

- Version aligned with `monaryo_flutter` 1.4.1; the API did not change. Added the missing `import` line to the README.

## [1.4.0] - 2026-12-17

### Added

- Purchase failure reasons (contract 7.5): Amazon errors carry `MonaryoException.failureReason` and the raw status name in
  `storeCode` (`FAILED` → `cancelled`, `PENDING` → `pending`, `INVALID_SKU` → `product_not_available`, `ALREADY_PURCHASED` →
  `product_already_owned`, the others `store_problem`). Existing `code` values did not change.
- Purchase attempt events (contract 3.6.1) are sent with `store: amazon`; `monaryo_flutter` 1.4.0 does the sending.

## [1.3.0] - 2026-12-14

### Changed

- Version aligned with `monaryo_flutter` 1.3.0; no API changes.

## [1.2.0] - 2026-12-14

### Added

- First release: the Amazon Appstore store layer for `monaryo_flutter` (`AmazonAppstore`), Amazon Appstore SDK 3.0.9.
