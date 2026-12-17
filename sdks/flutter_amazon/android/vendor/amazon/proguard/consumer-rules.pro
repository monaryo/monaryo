# Amazon Appstore SDK'nın istediği kurallar (developer.amazon.com, "Obfuscate the Code").
-dontwarn com.amazon.**
-keep class com.amazon.** { *; }
-keepattributes *Annotation*

# Çekirdek SDK bu sınıfı adıyla arar.
-keep class com.monaryo.amazon.AppstoreBillingClientFactory { <init>(); }
