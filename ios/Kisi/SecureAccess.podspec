Pod::Spec.new do |s|
  s.name = 'SecureAccess'
  s.version = '0.8.0'
  s.summary = 'Kisi reader SDK for iOS'
  s.homepage = 'https://github.com/kisi-inc/kisi-ios-st2u-framework'
  s.author = 'Kisi'
  s.license = { :type => 'Commercial' }
  s.source = { :git => s.homepage, :tag => s.version.to_s }
  s.platform = :ios, '15.0'
  s.vendored_frameworks = 'SecureAccess.xcframework'
end
