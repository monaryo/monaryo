require "json"

package = JSON.parse(File.read(File.join(__dir__, "package.json"), encoding: "UTF-8"))

# MonaryoSwift kaynakları sdks/swift'ten `npm run sync-native` ile ios/vendor altına aynalanır
# (CocoaPods podspec klasörü dışındaki dosyaları derleyemez). Ayna yoksa kurulum açık hatayla durur.
vendor_dir = File.join(__dir__, "ios", "vendor", "MonaryoSwift")
unless File.directory?(vendor_dir)
  raise "[@monaryo/react-native] ios/vendor/MonaryoSwift bulunamadı. Paket klasöründe 'npm run sync-native' çalıştırın."
end

# MonaryoSwift en az iOS 15 (StoreKit 2) ister; React Native'in alt sınırı daha yüksekse o kullanılır.
monaryo_min_ios = "15.0"
rn_min_ios = defined?(min_ios_version_supported) ? min_ios_version_supported : monaryo_min_ios
ios_target = Gem::Version.new(rn_min_ios) > Gem::Version.new(monaryo_min_ios) ? rn_min_ios : monaryo_min_ios

Pod::Spec.new do |s|
  s.name         = "MonaryoReactNative"
  s.version      = package["version"]
  s.summary      = package["description"]
  s.homepage     = "https://monaryo.com"
  s.license      = { :type => "Proprietary", :file => "LICENSE" }
  s.authors      = "Monaryo"
  s.platforms    = { :ios => ios_target }
  # Pod, React Native autolinking ile npm paketinden (:path) kurulur; kaynak npm tarball'ıdır.
  s.source       = { :http => "https://registry.npmjs.org/@monaryo/react-native/-/react-native-#{s.version}.tgz" }

  s.source_files = "ios/*.{h,m,mm,swift}", "ios/vendor/MonaryoSwift/**/*.swift"
  # Apple gizlilik bildirimi ayrı bir kaynak paketiyle gömülür; React Native de uygulama bildirimini buradan birleştirir.
  s.resource_bundles = { "MonaryoReactNative_Privacy" => ["ios/vendor/MonaryoSwift/PrivacyInfo.xcprivacy"] }
  s.private_header_files = "ios/*.h"
  # Paywall/ ve CustomerCenter/ ekranları SwiftUI ile çizilir, UIKit denetleyicileriyle modal sunulur;
  # teklif kodu ve abonelik yönetimi ekranları StoreKit'ten, imzalı yanıt doğrulaması (Ed25519) CryptoKit'tendir.
  s.frameworks   = "StoreKit", "SwiftUI", "UIKit", "CryptoKit", "AVFoundation", "Network"
  s.swift_version = "6.0"
  s.pod_target_xcconfig = { "DEFINES_MODULE" => "YES" }

  install_modules_dependencies(s)
end
