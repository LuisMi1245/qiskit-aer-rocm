#!/usr/bin/env bash
# Qiskit Aer 0.18.4 • Fedora 45 x86_64 • Radeon gfx1201 • CPython 3.15
set -Eeuo pipefail
shopt -s nullglob
die() { printf 'ERROR · %s\n' "$*" >&2; exit 1; }
paso() { printf '\n[%s/7] %s\n' "$1" "$2"; }

kit=$(cd -- "$(dirname -- "$0")" && pwd -P)
destino="$kit/producto"
jobs=${AER_JOBS:-2}
commit=75b0d8e308d001700e46617436c60f1d41be8378
dill_commit=e862cad2041c05f812791bb4998aa4ae5ba74fb3
py=/usr/bin/python3.15
rocm_bin=/usr/lib64/rocm/llvm/bin
hip_libdir=/usr/lib64

if [[ ${1:-} == --help || ${1:-} == -h ]]; then
    printf '%s\n' 'Uso: bash compilar.sh' \
        'Ejecutar dentro de Toolbx Fedora 45 x86_64 con acceso a gfx1201.' \
        'AER_JOBS=2 controla el paralelismo de Ninja. El resultado se guarda en producto/.'
    exit 0
fi
(( $# == 0 )) || die "Consulta bash compilar.sh --help."
[[ -e /run/.toolboxenv ]] || die "Ejecuta este script dentro de Toolbx."
[[ $(rpm -E '%fedora') == 45 && $(uname -m) == x86_64 ]] || die "Se requiere Fedora 45 x86_64."
[[ $jobs =~ ^[1-9][0-9]*$ ]] || die "AER_JOBS debe ser un entero positivo."
[[ -z ${HSA_OVERRIDE_GFX_VERSION:-} ]] || die "Desactiva HSA_OVERRIDE_GFX_VERSION para reconocer la GPU física."
[[ -c /dev/kfd && -r /dev/kfd && -w /dev/kfd ]] || die "Comprueba el acceso a /dev/kfd desde Toolbx."
[[ ! -e "$destino" && ! -L "$destino" ]] || die "Ya existe producto/. Archívalo o usa otra copia limpia del proyecto."
for archivo in seleccionar_gpu.hip fedora-rocm.patch validar.py Containerfile; do
    [[ -r "$kit/$archivo" ]] || die "Falta $archivo en la carpeta del proyecto."
done

# Aislar la compilación y los paquetes de usuario. Solo se retira nuestro temporal.
unset PYTHONPATH PYTHONHOME VIRTUAL_ENV PIP_TARGET PIP_PREFIX PIP_USER PIP_FIND_LINKS
unset CFLAGS CXXFLAGS CPPFLAGS LDFLAGS CPATH CPLUS_INCLUDE_PATH C_INCLUDE_PATH
unset SKBUILD_CMAKE_ARGS SKBUILD_CONFIGURE_OPTIONS SKBUILD_BUILD_OPTIONS
export PYTHONNOUSERSITE=1 PIP_DISABLE_PIP_VERSION_CHECK=1
cd "$kit"
run=$(mktemp -d "$kit/.trabajo-XXXXXXXX")
limpiar() {
    local estado=$?
    cd "$kit" || return 1
    if (( estado == 0 )); then
        rm -rf -- "$run"
    else
        printf '\nSe conservan los archivos de diagnóstico en %s\nRegistro: %s/compilacion.log\n' "$run" "$kit" >&2
    fi
}
trap limpiar EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
exec > >(tee "$kit/compilacion.log") 2>&1
out="$run/producto"
work="$run/qiskit-aer"
testpy="$run/prueba-env/bin/python"
cache="$out/wheelhouse"
sonda="$out/seleccionar_gpu"
mkdir -p "$cache" "$run/dill" "$run/tmp"
export TMPDIR="$run/tmp" PIP_CACHE_DIR="$run/pip-cache"
export ROCM_PATH=/usr HIP_PLATFORM=amd HIP_CLANG_PATH="$rocm_bin"
export CC="$rocm_bin/clang" CXX="$rocm_bin/clang++"

dependencias() {
    sudo dnf install -y git gcc-c++ gcc-gfortran cmake ninja-build binutils \
        python3.15 python3-devel python-pip-wheel openblas-devel lapack-devel \
        'cmake(nlohmann_json)' spdlog-devel fmt-devel rocminfo hipcc rocm-clang \
        rocm-hip-devel rocm-device-libs rocthrust-devel rocprim-devel hipcub-devel \
        rocm-omp-devel hipblas-devel hiprand-devel
    [[ -x $py && -x $CXX && -r /usr/lib64/cmake/hip/hip-config.cmake ]] || die "Comprueba Python, Clang e HIP de Fedora."
    [[ -r /usr/include/thrust/device_vector.h && -r "$hip_libdir/libamdhip64.so" ]] || die "Comprueba rocthrust-devel y rocm-hip-devel."
}

comprobar_hip() {
    rocminfo > "$run/rocminfo.txt"
    grep -E 'Name:[[:space:]]+gfx1201([[:space:]]|$)' "$run/rocminfo.txt" || die "rocminfo no enumera gfx1201."
    ocml=$(rpm -ql rocm-device-libs | awk '/\/ocml[.]bc$/ && !encontrado { print; encontrado=1 }')
    [[ -n $ocml && -r $ocml ]] || die "No se encontró ocml.bc en rocm-device-libs."
    HIP_DEVICE_LIB_PATH=${ocml%/*}
    export HIP_DEVICE_LIB_PATH
    hipcc --version
    hipcc -std=c++17 --offload-arch=gfx1201 -c "$kit/seleccionar_gpu.hip" -o "$run/sonda.o"
    "$CXX" "$run/sonda.o" -L"$hip_libdir" -lamdhip64 -o "$sonda"
    ldd "$sonda" > "$run/hip-ldd.txt"
    if grep -Fq 'not found' "$run/hip-ldd.txt" || ! grep -E 'libamdhip64[.]so.*=> /' "$run/hip-ldd.txt"; then
        cat "$run/hip-ldd.txt"
        die "Comprueba el enlace de la sonda con el runtime de HIP."
    fi
    "$sonda"
}

preparar_python() {
    "$py" -m venv "$run/build-env"
    "$py" -m venv "$run/prueba-env"
    # La activación también selecciona el intérprete que usa CMake.
    # shellcheck disable=SC1091
    source "$run/build-env/bin/activate"
    python -m pip install 'pip==26.3' 'setuptools==84.2.1' 'wheel==0.48.0' \
        'scikit-build==1.0.0' 'scikit-build-core==1.1.2' 'pybind11==3.1.0' 'auditwheel==6.8.2'
    python -m pip freeze --all > "$out/python-build.txt"
    python -m pip wheel --no-deps -w "$run/dill" "dill @ git+https://github.com/uqfoundation/dill@$dill_commit"
    local ruedas_dill=("$run"/dill/dill-*.whl)
    [[ ${#ruedas_dill[@]} == 1 ]] || die "Se esperaba un wheel de dill."
    python -m pip download --only-binary=:all: -d "$cache" "${ruedas_dill[0]}" \
        'qiskit==2.6.2' 'numpy==2.5.5' 'scipy==1.18.1' 'psutil==7.2.2' \
        'python-dateutil==4.0.0' 'rustworkx==0.18.1' 'stevedore==5.10.0' \
        'typing-extensions==4.16.0' 'tzdata==2026.6'
    "$testpy" -I -m pip install --no-index --find-links="$cache" 'qiskit==2.6.2' "${ruedas_dill[0]}"
    "$testpy" -I -c 'from qiskit import QuantumCircuit; QuantumCircuit(1)'
}

preparar_fuentes() {
    git clone --branch 0.18.4 --depth 1 --recurse-submodules https://github.com/Qiskit/qiskit-aer.git "$work"
    [[ $(git -C "$work" rev-parse HEAD) == "$commit" ]] || die "El commit de Aer no corresponde a la versión fijada."
    git -C "$work" apply --check "$kit/fedora-rocm.patch"
    git -C "$work" apply "$kit/fedora-rocm.patch"
    cp "$kit/fedora-rocm.patch" "$out/"
    python - "$work/src/simulators/statevector/chunk/cuda_kernels.hpp" <<'PY_CACHE'
from pathlib import Path
import sys
lines = Path(sys.argv[1]).read_text().splitlines()
types = ("double", "double", "thrust::complex<double>", "thrust::complex<double>", "uint_t")
actual = [line.strip() for line in lines if "cache[_MAX_THD /" in line]
expected = [f"__shared__ {t} cache[_MAX_THD / 32];" for t in types]
if actual != expected:
    raise SystemExit("Las cinco declaraciones de cuda_kernels.hpp no coinciden con la corrección para gfx1201.")
print("gfx1201: 5 declaraciones de memoria compartida verificadas.")
PY_CACHE
}

compilar_aer() {
    export QISKIT_AER_PACKAGE_NAME=qiskit-aer-gpu-rocm
    export QISKIT_ADD_CUDA_REQUIREMENTS=OFF
    export DISABLE_CONAN=ON
    export CMAKE_BUILD_PARALLEL_LEVEL="$jobs"
    export CMAKE_GENERATOR=Ninja
    export SKBUILD_CMAKE_BUILD_TYPE=Release SKBUILD_BUILD_VERBOSE=true
    local flags=(
        -DAER_THRUST_BACKEND=ROCM -DAER_ROCM_ARCH=gfx1201 -DAER_MPI=OFF
        -DAER_ENABLE_CUQUANTUM=OFF -DDISABLE_CONAN=ON -DBUILD_TESTS=OFF
        -DCMAKE_EXPORT_COMPILE_COMMANDS=ON
        "-DCMAKE_C_COMPILER=$CC" "-DCMAKE_CXX_COMPILER=$CXX" "-DCMAKE_HIP_COMPILER=$CXX"
        -DCMAKE_HIP_COMPILER_ROCM_ROOT=/usr -DHIP_DIR=/usr/lib64/cmake/hip
        -DCMAKE_CXX_STANDARD=17 -DCMAKE_HIP_STANDARD=17
        "-DPython_EXECUTABLE=$VIRTUAL_ENV/bin/python" "-DPython3_EXECUTABLE=$VIRTUAL_ENV/bin/python"
        "-DPYTHON_EXECUTABLE=$VIRTUAL_ENV/bin/python"
    )
    # scikit-build 1.x entrega los -D a CMake mediante CMAKE_ARGS.
    CMAKE_ARGS=$(python -c 'import shlex, sys; print(shlex.join(sys.argv[1:]))' "${flags[@]}")
    export CMAKE_ARGS
    printf 'CMAKE_ARGS=%s\nCMAKE_BUILD_PARALLEL_LEVEL=%s\n' "$CMAKE_ARGS" "$jobs"
    (
        cd "$work"
        python setup.py bdist_wheel --dist-dir "$cache"
    )
    wheel="$cache/qiskit_aer_gpu_rocm-0.18.4-cp315-cp315-linux_x86_64.whl"
    [[ -s "$wheel" ]] || die "No se generó el wheel CPython 3.15 para Linux x86_64."
}

validar() {
    cd "$out"
    "$testpy" -I -m pip install --no-index --find-links="$cache" "$wheel" 'qiskit==2.6.2'
    "$testpy" -I -m pip check
    "$testpy" -I -m pip list --format=freeze --exclude pip > python-runtime.txt
    cp "$kit/validar.py" "$kit/Containerfile" .
    "$testpy" -I - "$wheel" <<'PY_IDENTIDAD'
from importlib.metadata import distribution, version
import hashlib, sys, zipfile
from pathlib import Path
dist = distribution("qiskit-aer-gpu-rocm")
if dist.version != "0.18.4" or version("qiskit") != "2.6.2":
    raise SystemExit("Las versiones del entorno de pruebas no coinciden con las del kit.")
with zipfile.ZipFile(sys.argv[1]) as z:
    names = [n for n in z.namelist() if n.startswith("qiskit_aer/backends/controller_wrappers") and n.endswith(".so")]
    if len(names) != 1:
        raise SystemExit("No se encontró la extensión nativa esperada en el wheel.")
    name = names[0]
    with z.open(name) as a, Path(dist.locate_file(name)).open("rb") as b:
        if hashlib.file_digest(a,"sha256").digest() != hashlib.file_digest(b,"sha256").digest():
            raise SystemExit("El módulo instalado no coincide con el wheel.")
print("El módulo nativo instalado coincide con el del wheel.")
PY_IDENTIDAD
    "$testpy" -I -u -X faulthandler "$out/validar.py" 2>&1 | tee validacion.txt
    grep -qx 'VALIDACIÓN COMPLETA' validacion.txt || die "Las pruebas no terminaron."
}

auditar() {
    cd "$out"
    "$run/build-env/bin/auditwheel" show "$wheel" > auditwheel.txt
    mapfile -t modulos < <("$testpy" -I -c 'from pathlib import Path; import qiskit_aer; print(*sorted(Path(qiskit_aer.__file__).parent.rglob("*.so")), sep="\n")')
    [[ -n ${modulos[0]:-} ]] || die "No se encontraron las extensiones nativas."
    for modulo in "${modulos[@]}" "$out/seleccionar_gpu"; do
        printf '\n%s\n' "$modulo"
        ldd "$modulo"
        readelf -d "$modulo" | grep -E 'NEEDED|RUNPATH|RPATH' || true
    done > "$out/enlaces.txt"
    if grep -Fq 'not found' "$out/enlaces.txt"; then die "Hay bibliotecas sin resolver. Revisa enlaces.txt."; fi
    # Propietario RPM real de los ELF de sistema cargados, incluso si ldd resuelve mediante /lib64.
    {
        printf '%s\n' rocm-hip rocminfo
        awk '$2 == "=>" && $3 ~ /^\/(usr\/)?lib(64)?\// {print $3}' "$out/enlaces.txt" |
            sort -u | while IFS= read -r lib; do rpm -qf --qf '%{NAME}\n' "$(realpath "$lib")"; done
    } | sort -u > "$out/runtime-rpms.txt"
    rpm -qa --qf '%{NAME}-%{VERSION}-%{RELEASE}.%{ARCH}\n' | sort > "$out/fedora-build-rpms.txt"
    {
        cat /etc/fedora-release
        uname -srmo
        getconf GNU_LIBC_VERSION
        "$testpy" --version
        "$CXX" --version
        hipcc --version
        cmake --version
        printf 'Aer %s\ndill %s\n' "$commit" "$dill_commit"
        printf 'CMAKE_GENERATOR=%s\nCMAKE_BUILD_PARALLEL_LEVEL=%s\nCMAKE_ARGS=%s\n' "$CMAKE_GENERATOR" "$jobs" "$CMAKE_ARGS"
    } > configuracion.txt
    printf '3.15\n' > python-version.txt
    sha256sum -- wheelhouse/*.whl seleccionar_gpu validar.py Containerfile fedora-rocm.patch *.txt > SHA256SUMS
    sha256sum --check --quiet SHA256SUMS
    cd "$kit"
    mv -Tn -- "$out" "$destino"
    [[ ! -d $out ]] || die "El destino ya existe. Se conserva el resultado en $out."
}

paso 1 'Dependencias de Fedora'
dependencias
paso 2 'Detección de gfx1201 y ejecución del kernel HIP'
comprobar_hip
paso 3 'Entornos de CPython 3.15 y dependencias de Qiskit'
preparar_python
paso 4 'Fuentes de Aer 0.18.4 y configuración de Fedora'
preparar_fuentes
paso 5 'Compilación del wheel ROCm'
compilar_aer
paso 6 'Instalación local y comparación entre CPU y GPU'
validar
paso 7 'Bibliotecas nativas, versiones e integridad'
auditar
printf '\nProducto validado: %s\nWheel local: %s/wheelhouse/%s\n' "$destino" "$destino" "${wheel##*/}"
