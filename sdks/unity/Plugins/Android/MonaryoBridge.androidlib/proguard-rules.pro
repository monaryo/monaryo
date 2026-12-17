# C# katmanı köprüyü JNI ile ada göre çağırır (AndroidJavaClass / AndroidJavaProxy); küçültmede adlar korunmalıdır.
-keep class com.monaryo.unity.MonaryoUnityBridge { *; }
-keep interface com.monaryo.unity.MonaryoUnityCallback { *; }
# com.monaryo genel API'si yansıma kullanmaz; hata sınıfları köprüde kod/iletiyle okunur.
-keep class com.monaryo.MonaryoException { *; }
-keep class com.monaryo.MonaryoException$* { *; }
