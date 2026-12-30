# GHC and cabal in Alpine, whose C library can be linked statically: what
# tools/static/build.sh makes hago with, for any Linux
FROM alpine:3.20
RUN apk add --no-cache bash curl gcc g++ gmp-dev libffi-dev make musl-dev ncurses-dev perl tar xz
RUN case $(uname -m) in x86_64) for=alpine3_20 cabal=alpine3_12 ;; aarch64) for=alpine3_18 cabal=alpine3_22 ;; esac \
  && curl -fsSL https://downloads.haskell.org/~ghc/9.12.2/ghc-9.12.2-$(uname -m)-$for-linux.tar.xz | tar -xJ -C /tmp \
  && cd /tmp/ghc-9.12.2-* && ./configure --prefix=/opt/ghc && make install && rm -rf /tmp/ghc-* /opt/ghc/share/doc \
  && curl -fsSL https://downloads.haskell.org/~cabal/cabal-install-3.16.1.0/cabal-install-3.16.1.0-$(uname -m)-linux-$cabal.tar.xz | tar -xJ -C /usr/local/bin cabal
ENV PATH=/opt/ghc/bin:$PATH
RUN cabal update
