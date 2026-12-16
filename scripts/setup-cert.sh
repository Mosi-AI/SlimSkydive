#!/bin/zsh
set -euo pipefail

CERT_NAME="OpenSkydive Local Dev"
LOGIN_KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
if [[ ! -f "$LOGIN_KEYCHAIN" ]]; then
    LOGIN_KEYCHAIN="$HOME/Library/Keychains/login.keychain"
fi

if security find-identity -v -p codesigning "$LOGIN_KEYCHAIN" 2>/dev/null | grep -q "$CERT_NAME"; then
    echo "✅ 本地开发签名证书 '$CERT_NAME' 已就绪！"
    exit 0
fi

echo "🔐 正在生成本地 10 年期自签名代码签名证书: '$CERT_NAME' ..."
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

cat > "$TMP_DIR/cert.cnf" <<EOF
[ req ]
distinguished_name = req_dn
x509_extensions = v3_codesign
prompt = no

[ req_dn ]
CN = $CERT_NAME
O = OpenSkydive Local Development

[ v3_codesign ]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:FALSE
subjectKeyIdentifier = hash
EOF

openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "$TMP_DIR/dev.key" \
    -out "$TMP_DIR/dev.crt" \
    -days 3650 \
    -config "$TMP_DIR/cert.cnf" >/dev/null 2>&1

# Use legacy 3DES PKCS#12 MAC so macOS Keychain SecPKCS12Import accepts OpenSSL 3/4 output
openssl pkcs12 -export \
    -out "$TMP_DIR/dev.p12" \
    -inkey "$TMP_DIR/dev.key" \
    -in "$TMP_DIR/dev.crt" \
    -passout pass:openskydive \
    -keypbe PBE-SHA1-3DES \
    -certpbe PBE-SHA1-3DES \
    -macalg SHA1 >/dev/null 2>&1

echo "📥 正在导入证书与私钥到登录钥匙串 ($LOGIN_KEYCHAIN) ..."
security import "$TMP_DIR/dev.p12" \
    -k "$LOGIN_KEYCHAIN" \
    -P "openskydive" \
    -T /usr/bin/codesign \
    -T /usr/bin/security >/dev/null

echo "🛡️ 请在弹出的 macOS 验证框中输入密码或按 Touch ID，将该本地证书设为信任代码签名（仅需一次，以后重编译永久免重复授权）..."
security add-trusted-cert -r trustRoot -p codeSign -k "$LOGIN_KEYCHAIN" "$TMP_DIR/dev.crt"

if security find-identity -v -p codesigning "$LOGIN_KEYCHAIN" 2>/dev/null | grep -q "$CERT_NAME"; then
    echo "🎉 证书 '$CERT_NAME' 安装成功！现在运行 ./scripts/build-app.sh 编译后，macOS 辅助功能与录屏权限将永久保留。"
else
    echo "⚠️ 未检测到已受信任的 '$CERT_NAME' 签名身份（若取消了弹窗可重新执行 ./scripts/setup-cert.sh）。"
    exit 1
fi
