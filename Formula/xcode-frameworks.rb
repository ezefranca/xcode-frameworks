# Homebrew formula. This repository is its own tap:
#   brew tap ezefranca/xcode-frameworks https://github.com/ezefranca/xcode-frameworks
#   brew trust ezefranca/xcode-frameworks   # Homebrew asks this once for a tap that is not its own
#   brew install xcode-frameworks
class XcodeFrameworks < Formula
  desc "Read and set how an Xcode project links and embeds its frameworks"
  homepage "https://github.com/ezefranca/xcode-frameworks"
  url "https://github.com/ezefranca/xcode-frameworks.git", tag: "0.1.0"
  license "MIT"
  head "https://github.com/ezefranca/xcode-frameworks.git", branch: "main"

  depends_on xcode: ["16.0", :build]
  depends_on :macos

  def install
    system "swift", "build", "--disable-sandbox", "-c", "release"
    bin.install ".build/release/xcode-frameworks"
    # The agent skill; `xcode-frameworks skill` prints it.
    pkgshare.install "skills"
  end

  test do
    assert_equal version.to_s, shell_output("#{bin}/xcode-frameworks --version").strip
    assert_match "embed-sign", shell_output("#{bin}/xcode-frameworks --help")
  end
end
