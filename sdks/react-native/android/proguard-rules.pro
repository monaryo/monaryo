# com.monaryo genel API'si yansıma kullanmaz; hata sınıfları köprüde kod/iletiyle okunur.
-keep class com.monaryo.MonaryoException { *; }
-keep class com.monaryo.MonaryoException$* { *; }
