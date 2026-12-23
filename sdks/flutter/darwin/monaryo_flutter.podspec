Pod::Spec.new do |s|
  s.name             = 'monaryo_flutter'
  s.version          = '1.5.0'
  s.summary          = 'Monaryo Flutter SDK\'sının iOS ve macOS katmanı.'
  s.description      = 'Apple Ads ilişkilendirme jetonunu (AdServices) Dart katmanına verir; App Store iletilerini ve StoreKit iade ekranını açar.'
  s.homepage         = 'https://monaryo.com'
  s.license          = { :type => 'Proprietary', :file => '../LICENSE' }
  s.author           = { 'Monaryo' => 'https://monaryo.com' }
  s.source           = { :path => '.' }
  s.source_files     = 'monaryo_flutter/Sources/monaryo_flutter/**/*.swift'
  s.swift_version    = '5.0'

  s.ios.dependency 'Flutter'
  s.osx.dependency 'FlutterMacOS'
  s.ios.deployment_target = '13.0'
  s.osx.deployment_target = '10.15'
  # AdServices iOS 14.3 ve macOS 11.1 ile geldi; daha eski sürümde uygulama yine açılır.
  s.weak_frameworks  = 'AdServices'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
