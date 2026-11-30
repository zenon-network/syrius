Pod::Spec.new do |s|
  s.name                = 'zenon_native_libs'
  s.version             = '0.1.0'
  s.summary             = 'Prebuilt native FFI XCFrameworks (pow_links and argon2_ffi) for Syrius iOS.'
  s.description         = <<-DESC
    Vendors CI-built iOS device (arm64) and Simulator (arm64 + x86_64) dynamic
    XCFrameworks for zenon-network/znn-pow-links-cpp and zenon-network/argon2_ffi.
  DESC
  s.homepage            = 'https://github.com/zenon-network/syrius'
  s.license             = { :type => 'MIT' }
  s.author              = { 'Zenon Network' => 'portal@zenon.network' }
  s.source              = { :path => '.' }
  s.platform            = :ios, '15.0'
  s.vendored_frameworks = 'pow_links.xcframework', 'argon2_ffi.xcframework'
end
