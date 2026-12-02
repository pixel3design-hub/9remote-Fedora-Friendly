FROM fedora:45

ENV CARGO_HOME=/root/.cargo
ENV RUSTUP_HOME=/root/.rustup
ENV PATH=/root/.cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

RUN dnf install -y \
      bash \
      ca-certificates \
      cpio \
      curl \
      desktop-file-utils \
      file \
      gcc \
      gcc-c++ \
      gtk3-devel \
      libayatana-appindicator-gtk3-devel \
      librsvg2-devel \
      make \
      openssl-devel \
      patchelf \
      pkgconf-pkg-config \
      python3 \
      rpm-build \
      webkit2gtk4.1-devel \
      wget \
      xdg-utils \
    && dnf clean all

RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal \
    && rustup toolchain install stable \
    && rustup default stable

# Match the upstream Linux builder's approach: install a prebuilt Tauri CLI,
# avoiding a second compilation of the CLI itself in every workflow run.
RUN curl --proto '=https' --tlsv1.2 -sSf \
      https://raw.githubusercontent.com/cargo-bins/cargo-binstall/main/install-from-binstall-release.sh \
      | bash \
    && cargo binstall -y --locked 'tauri-cli@^2'

COPY scripts/build-rpm.sh /usr/local/bin/build-rpm.sh
RUN chmod 0755 /usr/local/bin/build-rpm.sh

ENTRYPOINT ["/usr/local/bin/build-rpm.sh"]
