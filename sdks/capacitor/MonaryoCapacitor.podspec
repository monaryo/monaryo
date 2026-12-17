require 'json'

package = JSON.parse(File.read(File.join(__dir__, 'package.json'), encoding: 'UTF-8'))

# MonaryoSwift kaynakları sdks/swift'ten `npm run sync-native` ile ios/vendor altına aynalanır
# (CocoaPods podspec klasörü dışındaki dosyaları derleyemez). Ayna yoksa kurulum açık hatayla durur.
vendor_dir = File.join(__dir__, 'ios', 'vendor', 'MonaryoSwift')
unless File.directory?(vendor_dir)
  raise "[@monaryo/capacitor] ios/vendor/MonaryoSwift bulunamadı. Paket klasöründe 'npm run sync-native' çalıştırın."
end

Pod::Spec.new do |s|
  s.name = 'MonaryoCapacitor'
  s.version = package['version']
  s.summary = package['description']
  s.license = { :type => 'Proprietary', :file => 'LICENSE' }
  s.homepage = package['homepage']
  s.author = package['author']
  # Pod, Capacitor CLI ile npm paketinden (:path) kurulur; kaynak npm tarball'ıdır.
  s.source = { :http => "https://registry.npmjs.org/@monaryo/capacitor/-/capacitor-#{s.version}.tgz" }
  # Köprü ve MonaryoSwift aynı modülde derlenir (köprüdeki `#if canImport(MonaryoSwift)` bunu karşılar).
  # Glob, 1.1.0'da eklenen klasörleri de (CustomerCenter, Networking/ResponseVerification, Store/SystemStoreUI) kapsar.
  s.source_files = 'ios/Sources/**/*.{swift,h,m}', 'ios/vendor/MonaryoSwift/**/*.swift'
  # Apple gizlilik bildirimi uygulamaya ayrı bir kaynak paketiyle gömülür.
  s.resource_bundles = { 'MonaryoCapacitor_Privacy' => ['ios/vendor/MonaryoSwift/PrivacyInfo.xcprivacy'] }
  s.ios.deployment_target = '16.0'
  # StoreKit 2, yerel paywall/Customer Center (SwiftUI, UIKit) ve imza doğrulaması (CryptoKit, Ed25519).
  s.frameworks = 'StoreKit', 'SwiftUI', 'UIKit', 'CryptoKit', 'AVFoundation', 'Network'
  s.dependency 'Capacitor'
  s.swift_version = '5.9'
end
