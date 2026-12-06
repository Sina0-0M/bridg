#!/usr/bin/env bash
# Builds the signed release APK with Debian/Ubuntu Android tools and the JetBrains Kotlin compiler.
# Packages: android-sdk-platform-23 aapt apksigner zipalign dalvik-exchange dexdump
set -euo pipefail
cd "$(dirname "$0")"
KOTLIN_HOME=${KOTLIN_HOME:-$HOME/tools/k19/package}
ANDROID_JAR=${ANDROID_JAR:-/usr/lib/android-sdk/platforms/android-23/android.jar}
KEYSTORE=${KEYSTORE:-$PWD/release.keystore}
KEYPASS=${KEYPASS:?set KEYPASS to the keystore password}
OUT=build/apk
rm -rf $OUT && mkdir -p $OUT/gen $OUT/classes $OUT/lib

aapt2 compile --dir app/res -o $OUT/res.zip
aapt2 link -o $OUT/base.apk -I "$ANDROID_JAR" --manifest app/AndroidManifest.xml --java $OUT/gen \
  --min-sdk-version 28 --target-sdk-version 33 --version-code 2 --version-name 1.1.0 $OUT/res.zip

javac -nowarn --release 8 -d $OUT/classes $(find $OUT/gen -name '*.java')
# Stub of the API 26 USSD callback class: only used to compile, never packaged.
mkdir -p $OUT/stub $OUT/stubsrc
cat > $OUT/stubsrc/'TelephonyManager$UssdResponseCallback.java' <<'JAVA'
package android.telephony;
public abstract class TelephonyManager$UssdResponseCallback {
    public TelephonyManager$UssdResponseCallback() {}
    public void onReceiveUssdResponse(TelephonyManager t, String request, CharSequence response) {}
    public void onReceiveUssdResponseFailed(TelephonyManager t, String request, int code) {}
}
JAVA
javac -nowarn --release 8 -cp "$ANDROID_JAR" -d $OUT/stub $OUT/stubsrc/*.java
javac -nowarn --release 8 -cp "$ANDROID_JAR:$OUT/stub" -d $OUT/classes app/java/*.java
"$KOTLIN_HOME/bin/kotlinc" core/*.kt app/src/*.kt -no-jdk -no-reflect -cp "$ANDROID_JAR:$OUT/classes:$OUT/stub" -d $OUT/classes \
  -jvm-target 1.8 -Xlambdas=class -Xsam-conversions=class -Xstring-concat=inline

# dx cannot read module descriptors or multi-release class folders
cp "$KOTLIN_HOME/lib/kotlin-stdlib.jar" $OUT/lib/stdlib.jar
cp "$KOTLIN_HOME/lib/annotations-13.0.jar" $OUT/lib/annotations.jar
zip -qd $OUT/lib/stdlib.jar 'META-INF/versions/*' module-info.class 2>/dev/null || true

dalvik-exchange -JXmx2g --dex --min-sdk-version=28 --output=$OUT/classes.dex $OUT/classes $OUT/lib/stdlib.jar $OUT/lib/annotations.jar

# dx does not desugar invokedynamic. A few unused stdlib helpers still contain it;
# fail the build if our own code contains it or calls one of those helpers.
if dexdump -d $OUT/classes.dex 2>/dev/null | awk '/Class descriptor/{ours=index($4,"Lir/dpb/")>0}
  ours && (/invoke-custom/ || /Lkotlin\/comparisons\/ComparisonsKt[^;]*;\.(compareBy|nullsFirst|nullsLast|then|thenDescending):/ || /Lkotlin\/streams\//){bad=1} END{exit !bad}'; then
  echo "unsupported invokedynamic path in app code" >&2; exit 1
fi

cp $OUT/base.apk $OUT/unsigned.apk
(cd $OUT && zip -qj unsigned.apk classes.dex)
zipalign -f -p 4 $OUT/unsigned.apk $OUT/aligned.apk
[ -f "$KEYSTORE" ] || keytool -genkeypair -keystore "$KEYSTORE" -storepass "$KEYPASS" -keypass "$KEYPASS" \
  -alias dpb -keyalg RSA -keysize 3072 -validity 10000 -dname "CN=DualPhone Bridge"
mkdir -p ../dist
apksigner sign --ks "$KEYSTORE" --ks-pass "pass:$KEYPASS" --key-pass "pass:$KEYPASS" \
  --v4-signing-enabled false --out ../dist/DPB-Gateway-1.1.0.apk $OUT/aligned.apk
apksigner verify --verbose ../dist/DPB-Gateway-1.1.0.apk
