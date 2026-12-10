# frozen_string_literal: true

cask "agrypnia" do
  version "1.3.4"
  sha256 "46c10117f6bcf12e8b4e82ab87e7e4342b45228792d80b209b163bb38babe543"

  url "https://github.com/AotianNeo/Agrypnia/releases/download/v#{version}/Agrypnia-#{version}.zip"
  name "Agrypnia"
  desc "Sovereign closed-lid vigil & on-demand virtual display app"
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
    Agrypnia works out of the box in GUI mode via closed-lid DesktopMode, and
    automatically enables native `AppliesOnLidClose` when SIP is disabled with
    `amfi_get_out_of_my_way=1`.

    Emergency built-in display restore hotkey: Ctrl+Opt+Cmd+R (or `agrypnia --restore-display`)

    Verify status after install:
      agrypnia --check
  EOS
end
