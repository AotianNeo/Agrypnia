# frozen_string_literal: true

cask "agrypnia" do
  version "1.1.0"
  sha256 "77ffd188670ebac8d2532a21bce297e05ee93bd7d45cc9e7d40e4efacdf8e0e7"

  url "https://github.com/AotianNeo/Agrypnia/releases/download/v#{version}/Agrypnia-#{version}.zip"
  name "Agrypnia"
  desc "Sovereign closed-lid, DarkWake & virtual-display vigil engine"
  homepage "https://github.com/AotianNeo/Agrypnia"

  depends_on macos: :ventura

  app "Agrypnia.app"
  binary "#{appdir}/Agrypnia.app/Contents/MacOS/Agrypnia", target: "agrypnia"

  postflight_steps do
    run "/usr/bin/xattr",
        args: ["-dr", "com.apple.quarantine", "{{appdir}}/Agrypnia.app"]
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

    Emergency built-in display restore hotkey: Ctrl+Opt+Cmd+R (or `agrypnia --restore-display`)

    Verify handshake after install:
      agrypnia --check
  EOS
end
