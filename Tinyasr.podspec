require "json"

package = JSON.parse(File.read(File.join(__dir__, "package.json")))

Pod::Spec.new do |s|
  s.name         = "Tinyasr"
  s.version      = package["version"]
  s.summary      = package["description"]
  s.homepage     = package["homepage"]
  s.license      = package["license"]
  s.authors      = package["author"]

  s.platforms    = { :ios => min_ios_version_supported }
  s.source       = { :git => "https://github.com/SanchitDang/react-native-tinyasr.git", :tag => "v#{s.version}" }

  s.source_files = "ios/*.{h,mm}"
  s.vendored_frameworks = "ios/TinyasrCore.xcframework"
  s.frameworks = "AVFoundation", "AudioToolbox", "CoreMedia"
  s.libraries = "z"
  s.public_header_files = "ios/include/*.h"

  install_modules_dependencies(s)
end
