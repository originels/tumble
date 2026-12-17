cask "tumble" do
  version "0.3.0"
  sha256 "8cab92e2b5a82d47846b955dd60085cb4a718160288904baab4b732e48db4eea"

  url "https://github.com/originels/tumble/releases/download/v#{version}/Tumble.dmg"
  name "Tumble"
  desc "Finder thumbnails and Quick Look 3D preview for .blend, .fbx, .glb and .gltf"
  homepage "https://originels.github.io/tumble/"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: ">= :ventura"

  app "Tumble.app"

  uninstall quit: "io.github.originels.tumble"

  zap trash: [
    "~/Library/Containers/io.github.originels.tumble.preview",
    "~/Library/Containers/io.github.originels.tumble.thumbnail",
  ]

  caveats <<~EOS
    Open Tumble once so Finder starts using it; you can close it afterwards.

    Tumble is not notarized by Apple yet. If macOS refuses to open it, go to
    System Settings > Privacy & Security and click "Open Anyway".
  EOS
end
