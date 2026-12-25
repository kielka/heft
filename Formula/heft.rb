class Heft < Formula
  desc "Move and resize windows by dragging them anywhere with a modifier key"
  homepage "https://github.com/kielka/heft"
  url "https://github.com/kielka/heft.git", tag: "v1.3.0"
  license "MIT"
  head "https://github.com/kielka/heft.git", branch: "main"

  depends_on :macos

  # Homebrew can't write to /Applications or sign the app with the user's own
  # certificate, so the app itself is built by `heft install`
  def install
    libexec.install "src", "install.sh", "remove.sh"
    (libexec/"assets").install "assets/Icon.swift"
    (bin/"heft").write <<~SH
      #!/bin/bash
      case "${1:-}" in
        install) exec /bin/bash "#{opt_libexec}/install.sh" ;;
        remove) exec /bin/bash "#{opt_libexec}/remove.sh" ;;
        *)
          echo "Usage:"
          echo "  heft install   build Heft and put it in /Applications (also after an update)"
          echo "  heft remove    remove Heft and its settings"
          ;;
      esac
    SH
  end

  def caveats
    <<~EOS
      To finish, build the app and put it in /Applications:
        heft install

      Run it again after every `brew upgrade`.
      Before `brew uninstall heft`, run:
        heft remove
    EOS
  end

  test do
    assert_match "heft install", shell_output("#{bin}/heft")
  end
end
