#!/bin/bash

set -e

# --------------------------------
# Ensure $HOME is defined properly
# --------------------------------
if [[ ! "$HOME" =~ ^/ ]]; then
  echo -e "${RED}⚠ Detected invalid \$HOME: '$HOME'. Fixing...${RESET}"
  export HOME="$(eval echo ~$USER)"
  echo -e "${GREEN}✔ HOME corrected to: $HOME${RESET}"
fi

# Fix PATH so basic commands are found
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:$PATH"

GREEN="\033[0;32m"
RED="\033[0;31m"
CYAN="\033[0;36m"
RESET="\033[0m"

BDB_PREFIX="$(pwd)/db4"
COMPILED_DIR="$(pwd)/compiled_wallets_macos"

echo -e "${CYAN}============================="
echo -e " DogecoinEV macOS (x86_64) Builder"
echo -e "=============================${RESET}"

# --------------------------
# 1. Build type
# --------------------------
echo -e "\n${GREEN}Select build type:${RESET}"
echo "1) Daemon only"
echo "2) Daemon + Qt Wallet (full)"
echo "3) Qt Wallet only"
read -rp "Enter choice [1-3]: " BUILD_CHOICE

# --------------------------
# 2. Strip?
# --------------------------
read -rp $'\nDo you want to strip the binaries after build? (y/n): ' STRIP_BIN

# --------------------------
# 3. Create .app + .dmg?
# --------------------------
read -rp $'\nDo you want to create a .app and DMG for Qt Wallet? (y/n): ' MAKE_DMG

# --------------------------
# macOS x86_64 Environment
# --------------------------
export PATH="/usr/local/bin:/opt/homebrew/bin:$PATH"

echo -e "\n${GREEN}>>> Installing build dependencies via brew...${RESET}"
brew install automake libtool berkeley-db@4 boost openssl@1.1 libevent qt@5 qrencode miniupnpc zeromq pkg-config create-dmg

# --------------------------
# Protobuf 3.6.1 (Legacy compatible)
# --------------------------
PROTOBUF_DIR="$HOME/local/protobuf-3.6.1"
PROTOBUF_TAR="protobuf-cpp-3.6.1.tar.gz"
PROTOBUF_URL="https://github.com/protocolbuffers/protobuf/releases/download/v3.6.1/${PROTOBUF_TAR}"

if [ ! -f "$PROTOBUF_DIR/bin/protoc" ]; then
    echo -e "${GREEN}>>> Installing Protobuf 3.6.1...${RESET}"
    mkdir -p "$HOME/local"
    CUR_DIR="$(pwd)"
    cd /tmp
    curl -LO "$PROTOBUF_URL"
    tar -xvf "$PROTOBUF_TAR"
    cd protobuf-3.6.1
    ./configure --prefix="$PROTOBUF_DIR"
    make -j"$(sysctl -n hw.logicalcpu)"
    make install
    cd "$CUR_DIR"
else
    echo -e "${CYAN}✔ Protobuf 3.6.1 already installed${RESET}"
fi

if [ ! -f "$PROTOBUF_DIR/lib/pkgconfig/protobuf.pc" ]; then
    mkdir -p "$PROTOBUF_DIR/lib/pkgconfig"
    cat > "$PROTOBUF_DIR/lib/pkgconfig/protobuf.pc" <<EOF
prefix=$PROTOBUF_DIR
exec_prefix=\${prefix}
libdir=\${exec_prefix}/lib
includedir=\${prefix}/include

Name: Protocol Buffers
Description: Google's Data Interchange Format
Version: 3.6.1
Libs: -L\${libdir} -lprotobuf
Cflags: -I\${includedir}
EOF
fi

# --------------------------
# Clone or Update DogecoinEV
# --------------------------
if [ ! -d "DogecoinEV" ]; then
    echo -e "${GREEN}>>> Cloning DogecoinEV...${RESET}"
    git clone https://github.com/DogecoinEV-Foundation/DogecoinEV.git
else
    echo -e "${GREEN}>>> Updating DogecoinEV...${RESET}"
    cd DogecoinEV && git pull && cd ..
fi

cd DogecoinEV

# --------------------------
# Set Environment for Intel macOS
# --------------------------
echo -e "${CYAN}✔ Using macOS x86_64 environment${RESET}"

export PATH="/usr/local/opt/berkeley-db@4/bin:/usr/local/opt/qt@5/bin:$PATH"
export BOOST_ROOT="/usr/local/opt/boost"
export BOOST_INCLUDEDIR="$BOOST_ROOT/include"
export BOOST_LIBRARYDIR="$BOOST_ROOT/lib"
export LDFLAGS="-L/usr/local/opt/berkeley-db@4/lib -L/usr/local/opt/qt@5/lib -L$BOOST_LIBRARYDIR $LDFLAGS"
export CPPFLAGS="-I/usr/local/opt/berkeley-db@4/include -I/usr/local/opt/qt@5/include -I$BOOST_INCLUDEDIR $CPPFLAGS"
export PKG_CONFIG_PATH="/usr/local/opt/qt@5/lib/pkgconfig:$PKG_CONFIG_PATH"

export PATH="$PROTOBUF_DIR/bin:$PATH"
export LD_LIBRARY_PATH="$PROTOBUF_DIR/lib:$LD_LIBRARY_PATH"
export PKG_CONFIG_PATH="$PROTOBUF_DIR/lib/pkgconfig:$PKG_CONFIG_PATH"
export LDFLAGS="-L$PROTOBUF_DIR/lib $LDFLAGS"
export CPPFLAGS="-I$PROTOBUF_DIR/include $CPPFLAGS"
export PROTOC="$PROTOBUF_DIR/bin/protoc"

export CXXFLAGS="-std=c++11 -mmacosx-version-min=10.14 -arch x86_64"
export CFLAGS="-mmacosx-version-min=10.14 -arch x86_64"

# --------------------------
# Apply Patches if Needed
# --------------------------
echo -e "${GREEN}>>> Applying macOS build fixes...${RESET}"

BOOST_FILES=("src/init.cpp" "src/torcontrol.cpp" "src/validation.cpp" "src/validationinterface.cpp" "src/scheduler.cpp")
for FILE in "${BOOST_FILES[@]}"; do
    if [ -f "$FILE" ] && ! grep -q "BOOST_BIND_GLOBAL_PLACEHOLDERS" "$FILE"; then
        sed -i.bak '1i\
#define BOOST_BIND_GLOBAL_PLACEHOLDERS\
' "$FILE"
    fi
done

# --------------------------
# Configure + Build
# --------------------------
CONFIGURE_ARGS="--build=x86_64-apple-darwin --host=x86_64-apple-darwin --with-incompatible-bdb --with-boost-libdir=$BOOST_LIBRARYDIR --with-protobuf=$PROTOBUF_DIR"

echo -e "${GREEN}>>> Running autogen.sh...${RESET}"
chmod +x share/genbuild.sh autogen.sh
./autogen.sh

echo -e "${GREEN}>>> Configuring...${RESET}"
if [[ "$BUILD_CHOICE" == "1" ]]; then
    ./configure $CONFIGURE_ARGS --without-gui
elif [[ "$BUILD_CHOICE" == "2" ]]; then
    ./configure $CONFIGURE_ARGS --with-gui=qt5
elif [[ "$BUILD_CHOICE" == "3" ]]; then
    ./configure $CONFIGURE_ARGS --disable-wallet --with-gui=qt5
fi

echo -e "${GREEN}>>> Compiling DogecoinEV...${RESET}"
make -j"$(sysctl -n hw.logicalcpu)"

mkdir -p "$COMPILED_DIR"
[[ "$BUILD_CHOICE" =~ [12] ]] && cp src/dogecoinevd src/dogecoinev-cli src/dogecoinev-tx "$COMPILED_DIR/" 2>/dev/null || true
[[ "$BUILD_CHOICE" =~ [23] ]] && cp src/qt/dogecoinev-qt "$COMPILED_DIR/" 2>/dev/null || true

# --------------------------
# Strip Binaries
# --------------------------
if [[ "$STRIP_BIN" =~ ^[Yy]$ ]]; then
    echo -e "${GREEN}>>> Stripping binaries...${RESET}"
    strip "$COMPILED_DIR"/* || true
fi

# --------------------------
# Bundle Qt + DMG (Optional)
# --------------------------
if [[ "$MAKE_DMG" =~ ^[Yy]$ && -f "$COMPILED_DIR/dogecoinev-qt" ]]; then
    echo -e "${GREEN}>>> Creating macOS .app bundle...${RESET}"
    APP_BUNDLE_DIR="${COMPILED_DIR}/DogecoinEV-Qt.app"
    mkdir -p "$APP_BUNDLE_DIR/Contents/MacOS" "$APP_BUNDLE_DIR/Contents/Resources"

    cp "$COMPILED_DIR/dogecoinev-qt" "$APP_BUNDLE_DIR/Contents/MacOS/"
    cat > "$APP_BUNDLE_DIR/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>dogecoinev-qt</string>
  <key>CFBundleIdentifier</key>
  <string>com.dogecoinev.wallet</string>
  <key>CFBundleName</key>
  <string>DogecoinEV</string>
  <key>CFBundleVersion</key>
  <string>1.0</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
</dict>
</plist>
EOF

    echo -e "${GREEN}>>> Running macdeployqt...${RESET}"
    macdeployqt "$APP_BUNDLE_DIR" -qmldir=. || echo -e "${RED}⚠ macdeployqt failed, check Qt PATH.${RESET}"

    echo -e "${GREEN}>>> Creating DMG...${RESET}"
    DMG_PATH="${COMPILED_DIR}/DogecoinEV-Wallet.dmg"
    create-dmg \
      --volname "DogecoinEV Wallet" \
      --window-pos 200 120 \
      --window-size 600 300 \
      --icon-size 100 \
      --icon "DogecoinEV-Qt.app" 175 120 \
      --hide-extension "DogecoinEV-Qt.app" \
      --app-drop-link 425 120 \
      "$DMG_PATH" \
      "$COMPILED_DIR"

    echo -e "${GREEN}✔ DMG created at: $DMG_PATH${RESET}"
fi

echo -e "\n${CYAN}✔ Build complete! Binaries in: ${COMPILED_DIR}${RESET}"
