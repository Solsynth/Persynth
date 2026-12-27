#!/bin/bash

set -e

# Target Android compileSdk for all patched plugin modules.
# Override on CI with:  MAX_COMPILE_SDK=37 ./patch-android-gradle-cfg.sh
: "${MAX_COMPILE_SDK:=37}"

PUB_CACHE="${PUB_CACHE:-${HOME}/.pub-cache/hosted/pub.dev}"
export LC_ALL=C

# Counters
patched_gradle=0
patched_gradle_kts=0

replace_in_file() {
  local expression="$1"
  local file="$2"
  if [[ "$(uname)" == "Darwin" ]]; then
    sed -i '' -E "$expression" "$file"
  else
    sed -i -E "$expression" "$file"
  fi
}

echo "Patching Flutter plugin compileSdk versions to ${MAX_COMPILE_SDK} in ${PUB_CACHE}"

# Groovy DSL — only touch files that declare a compileSdk at all.
# Patterns must cover every declaration style found in pub cache:
#   compileSdkVersion 34 | compileSdkVersion = 34 | compileSdk 34 |
#   compileSdk = 34 | compileSdk=34 (FlutterFire local-config.gradle)
while IFS= read -r file; do
  if grep -E 'compileSdk(Version)?[[:space:]]*([=:][[:space:]]*)?[0-9]+' "$file" >/dev/null; then
    replace_in_file "s/compileSdkVersion([[:space:]]*([=:][[:space:]]*)?)[0-9]+/compileSdkVersion\1${MAX_COMPILE_SDK}/g" "$file"
    replace_in_file "s/compileSdkVersion([[:space:]]*\\([[:space:]]*)[0-9]+([[:space:]]*\\))/compileSdkVersion\1${MAX_COMPILE_SDK}\2/g" "$file"
    replace_in_file "s/compileSdk([[:space:]]*([=:][[:space:]]*)?)[0-9]+/compileSdk\1${MAX_COMPILE_SDK}/g" "$file"
    patched_gradle=$((patched_gradle + 1))
  fi
done < <(find "$PUB_CACHE" -type f -name "*.gradle" 2>/dev/null)

# Kotlin DSL
while IFS= read -r file; do
  if grep -E 'compileSdk(Version)?[[:space:]]*([=:][[:space:]]*)?[0-9]+' "$file" >/dev/null; then
    replace_in_file "s/compileSdkVersion([[:space:]]*([=:][[:space:]]*)?)[0-9]+/compileSdkVersion\1${MAX_COMPILE_SDK}/g" "$file"
    replace_in_file "s/compileSdkVersion([[:space:]]*\\([[:space:]]*)[0-9]+([[:space:]]*\\))/compileSdkVersion\1${MAX_COMPILE_SDK}\2/g" "$file"
    replace_in_file "s/compileSdk([[:space:]]*([=:][[:space:]]*)?)[0-9]+/compileSdk\1${MAX_COMPILE_SDK}/g" "$file"
    patched_gradle_kts=$((patched_gradle_kts + 1))
  fi
done < <(find "$PUB_CACHE" -type f -name "*.gradle.kts" 2>/dev/null)
echo "Done: patched $patched_gradle *.gradle, $patched_gradle_kts *.gradle.kts to ${MAX_COMPILE_SDK}."

# AGP 9 rejects the non-optimized default ProGuard file.
patched_proguard=0
while IFS= read -r file; do
  if grep -q 'proguard-android\.txt' "$file"; then
    replace_in_file "s/proguard-android\\.txt/proguard-android-optimize.txt/g" "$file"
    patched_proguard=$((patched_proguard + 1))
  fi
done < <(find "$PUB_CACHE" -type f \( -path "*/android/build.gradle" -o -path "*/android/build.gradle.kts" \) 2>/dev/null)
echo "Done: patched $patched_proguard ProGuard default files."

# cargokit (used by irondash_engine_context and super_native_extensions)
# predates AGP 9 / Gradle 9: compileSdkVersion is now "android-37.0" and
# Project.exec() has been removed.
patched_cargokit=0
while IFS= read -r file; do
  if ! grep -q 'org.gradle.process.ExecOperations' "$file"; then
    perl -0pi -e 's/import org\.apache\.tools\.ant\.taskdefs\.condition\.Os\n/import org.apache.tools.ant.taskdefs.condition.Os\nimport org.gradle.process.ExecOperations\nimport javax.inject.Inject\n/' "$file"
    perl -0pi -e 's/abstract class CargoKitBuildTask extends DefaultTask \{\n/abstract class CargoKitBuildTask extends DefaultTask {\n\n    \@Inject\n    abstract ExecOperations getExecOperations()\n/' "$file"
  fi
  perl -pi -e 's/project\.exec \{/execOperations.exec {/g' "$file"
  perl -0pi -e 's/compileSdkVersion = plugin\.project\.android\.compileSdkVersion\.substring\(8\) as int/compileSdkVersion = (plugin.project.android.compileSdkVersion =~ \/[0-9]+\/)[0] as int/g' "$file"
  patched_cargokit=$((patched_cargokit + 1))
done < <(find "$PUB_CACHE" -type f -path "*/cargokit/gradle/plugin.gradle" 2>/dev/null)
echo "Done: patched $patched_cargokit cargokit Gradle scripts."
