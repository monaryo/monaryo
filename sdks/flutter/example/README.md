# monaryo_example

Monaryo Flutter SDK'sı için minimal örnek: teklif listesi, satın alma ve geri yükleme.

```bash
flutter run --dart-define=MONARYO_API_KEY=mpk_xxx --dart-define=MONARYO_BASE_URL=http://localhost:8080
```

`MONARYO_BASE_URL` verilmezse `https://api.monaryo.com` kullanılır.

Web'de gerçek web ödemesi (konsolda ödeme sağlayıcısı bağlı olmalı; dönüş adresi olarak `http://localhost:5000`
kökenini izinli listeye ekleyin, `http` yalnız sandbox uygulamada kabul edilir):

```bash
flutter run -d chrome --web-port=5000 --dart-define=MONARYO_API_KEY=mpk_xxx --dart-define=MONARYO_BASE_URL=http://localhost:8080
```
