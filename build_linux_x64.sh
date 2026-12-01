#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd "$(dirname "$0")" && pwd)
project_dir=
build_dir=
artifacts_dir="$script_dir/artifacts"
config=Release
parallel=4
while (( $# )); do
    case "$1" in
        --project-dir) project_dir=${2:?missing project directory}; shift 2 ;;
        --build-dir) build_dir=${2:?missing build directory}; shift 2 ;;
        --artifacts-dir) artifacts_dir=${2:?missing artifacts directory}; shift 2 ;;
        --config) config=${2:?missing configuration}; shift 2 ;;
        --parallel) parallel=${2:?missing job count}; shift 2 ;;
        *) echo "Unknown argument: $1" >&2; exit 2 ;;
    esac
done
[[ -n "$project_dir" ]] || { echo '--project-dir is required' >&2; exit 2; }
[[ $(uname -s) == Linux && $(uname -m) == x86_64 ]] || { echo 'Linux x86_64 is required' >&2; exit 2; }
[[ $parallel =~ ^[1-9][0-9]*$ ]] || { echo '--parallel must be a positive integer' >&2; exit 2; }
case "$config" in Release|Debug|RelWithDebInfo|MinSizeRel) ;; *) echo "Unknown configuration: $config" >&2; exit 2 ;; esac

project_dir=$(cd "$project_dir" && pwd)
build_dir=${build_dir:-"$project_dir/build-linux-x64-gcc"}
version=$(python3 - "$project_dir/CMakeLists.txt" <<'PY'
import pathlib, re, sys
text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
match = re.search(r'set\(RADRAY_DXC_PACKAGE_VERSION\s+"([0-9A-Za-z][0-9A-Za-z._+-]*)"\)', text)
if not match:
    sys.exit("Missing or invalid RADRAY_DXC_PACKAGE_VERSION")
print(match[1])
PY
)
mkdir -p "$artifacts_dir"
artifacts_dir=$(cd "$artifacts_dir" && pwd)
name="dxc-linux-x64-$version.zip"
[[ ! -e "$artifacts_dir/$name" ]] || { echo "Asset already exists: $artifacts_dir/$name" >&2; exit 1; }

cmake -S "$project_dir" -B "$build_dir" -G Ninja -C "$project_dir/cmake/caches/PredefinedParams.cmake" \
    -DCMAKE_BUILD_TYPE="$config" -DCMAKE_C_COMPILER=gcc -DCMAKE_CXX_COMPILER=g++ \
    -DLLVM_PARALLEL_LINK_JOBS=2 -DENABLE_SPIRV_CODEGEN=ON \
    -DLIBCLANG_BUILD_STATIC=OFF -DHLSL_INCLUDE_TESTS=OFF -DSPIRV_BUILD_TESTS=OFF \
    -DLLVM_INCLUDE_TESTS=OFF -DSPIRV_WERROR=OFF '-DCMAKE_INSTALL_RPATH=$ORIGIN/../lib'
cmake --build "$build_dir" --config "$config" --target dxcompiler dxc dxildll --parallel "$parallel"

# Validate the consumer-visible archive before exposing the final asset.
work=$(mktemp -d "$artifacts_dir/.linux-x64-XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
python3 "$project_dir/utils/package_radray_sdk.py" --build "$build_dir" --config "$config" \
    --platform linux --arch x64 --no-build --out "$work" --version "$version"
mkdir "$work/sdk"
(cd "$work/sdk" && cmake -E tar xf "$work/$name")
env -u LD_LIBRARY_PATH "$work/sdk/bin/dxc" --version

mkdir "$work/consumer"
cat > "$work/consumer/CMakeLists.txt" <<'CMAKE'
cmake_minimum_required(VERSION 3.17.2)
project(RadRayDXCSmoke LANGUAGES CXX)
find_package(RadRayDXC CONFIG REQUIRED COMPONENTS Headers Compiler Validator CLI PATHS "${SDK_PREFIX}" NO_DEFAULT_PATH)
add_executable(wire_probe "${PROBE_SOURCE}")
target_compile_features(wire_probe PRIVATE cxx_std_17)
target_link_libraries(wire_probe PRIVATE RadRayDXC::Compiler)
CMAKE
cmake -S "$work/consumer" -B "$work/consumer-build" -G Ninja -DCMAKE_CXX_COMPILER=g++ \
    -DSDK_PREFIX="$work/sdk" -DPROBE_SOURCE="$project_dir/utils/radray_wire_probe.cpp"
cmake --build "$work/consumer-build" --target wire_probe
env -u LD_LIBRARY_PATH "$work/consumer-build/wire_probe" \
    "$project_dir/tools/clang/test/RadRay/ok_compute.hlsl" 60 3 | tee "$work/probe.log"
grep -Fx 'metadata deterministic=yes' "$work/probe.log" >/dev/null
schema=$(sed -n 's/^abi=[0-9][0-9]* metadataSchema=\([0-9][0-9]*\)$/\1/p' "$work/probe.log")
[[ -n $schema ]]
for lane in DXIL SPIRV; do
    grep -Eq "^=== $lane lane: metadata [1-9][0-9]* bytes, bytecode [1-9][0-9]* bytes ===$" "$work/probe.log"
done
for target in 0 1; do
    grep -Eq "^  schema=$schema .* target=$target stageMask=0x4$" "$work/probe.log"
done

"$work/sdk/bin/dxc" -spirv -fspv-target-env=vulkan1.2 -T cs_6_0 -E CsMain \
    "$project_dir/tools/clang/test/RadRay/ok_compute.hlsl" -Fo "$work/compute.spv"
env -u LD_LIBRARY_PATH "$work/consumer-build/wire_probe" "$work/compute.spv" --import-compute

ln -- "$work/$name" "$artifacts_dir/$name"
sha256sum "$artifacts_dir/$name"
if [[ -n ${GITHUB_OUTPUT:-} ]]; then
    echo "artifact=$artifacts_dir/$name" >> "$GITHUB_OUTPUT"
fi
