# frozen_string_literal: true

cask "agrypnia" do
  version "1.0.0"
  sha256 "c21d77225451b670fe73e54fbcbd7e318b66eaf44635daa0c69cb7402fc05121"

  url "https://github.com/AotianNeo/Agrypnia/releases/download/v#{version}/Agrypnia-#{version}.zip"
  name "Agrypnia"
  desc "Sovereign closed-lid vigil engine via native powerd assertions"
  homepage "https://github.com/AotianNeo/Agrypnia"

  depends_on macos: ">= :ventura"

  app "Agrypnia.app"
  binary "#{appdir}/Agrypnia.app/Contents/MacOS/Agrypnia", target: "agrypnia"

  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-dr", "com.apple.quarantine", "#{appdir}/Agrypnia.app"],
                   sudo: false
  end

  uninstall quit: "com.aotianneo.agrypnia"

  zap trash: [
    "~/Library/LaunchAgents/com.aotianneo.agrypnia.app.plist",
    "~/Library/Preferences/com.aotianneo.agrypnia.plist",
  ]

  caveats <<~EOS
    Agrypnia uses Apple's private `AppliesOnLidClose` powerd assertion entitlement
    (`com.apple.private.iokit.assertonlidclose`). It requires:
      1. SIP disabled (`csrutil status` -> disabled)
      2. Custom entitlement acceptance (e.g. `amfi_get_out_of_my_way=1` in boot-args)

    Verify handshake after install:
      agrypnia --check
  EOS
end
