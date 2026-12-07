# Qiskit Aer con ROCm para Radeon RX 9070 XT

**Fedora 45 x86_64 · gfx1201 · CPython 3.15 · Qiskit 2.6.2 · Aer 0.18.4**

Este proyecto construye un wheel de Aer a partir del código fuente, lo instala en un entorno de prueba independiente y comprueba su ejecución en la GPU. El único comando de construcción es **`bash compilar.sh`**. Al terminar, `producto/` contiene el wheel, las dependencias de Python, las pruebas y los informes necesarios para reutilizarlo.

La construcción descarga las fuentes y las dependencias. El ZIP incluye la receta de compilación. El binario se genera en el equipo que ejecuta el script.

## 1. Preparar el equipo

| Requisito | Qué comprobar |
|---|---|
| Anfitrión Linux x86_64 | El controlador `amdgpu` está cargado y el usuario tiene acceso a `/dev/kfd` y al nodo de renderizado de la Radeon en `/dev/dri/`. |
| Radeon RX 9070 XT | ROCm debe identificarla como `gfx1201`. El script comprueba que puede ejecutar un kernel y leer su resultado. |
| Toolbx y Podman | Usa una Toolbx Fedora 45 nueva. Los paquetes de desarrollo se instalan con DNF dentro del contenedor. |
| Red y almacenamiento | Se necesita acceso a los repositorios de Fedora, GitHub y PyPI. Deja varios GB libres en la carpeta personal y en el almacenamiento de contenedores. |
| Memoria | El valor predeterminado es de dos trabajos de Ninja. Si hay presión de memoria, usa `AER_JOBS=1 bash compilar.sh` en lugar del comando normal. |

Toolbx comparte el kernel, los dispositivos y la carpeta personal con el anfitrión. La compilación utiliza sus propias fuentes, entornos y caché de pip dentro de la carpeta del proyecto. No hace falta instalar ROCm en el escritorio ni activar un entorno Python. Trabaja como usuario normal y deja que el script invoque `sudo` únicamente para DNF.

## 2. Compilar desde cero

### En el anfitrión Fedora

Guarda este repositorio en tus `~/Descargas`. Si estás dentro de otra Toolbx, sal con `exit`. Comprueba que el nombre del contenedor y la carpeta de destino estén libres. El bloque de extracción comprueba primero que la carpeta de destino esté libre.

```bash
toolbox --version
podman --version
toolbox list
ls -l /dev/kfd /dev/dri/renderD*
df -h "$HOME"
```

Si necesitas instalar las herramientas en Fedora convencional, puedes usar `sudo dnf install toolbox podman unzip` en el anfitrión. Para un proyecto limpio, elige una carpeta nueva si ya existe `~/qiskit-aer-rocm`. Si ya utilizas el nombre `aer-rocm-f45`, elige otro nombre libre y úsalo en ambos comandos de Toolbx.

```bash
test ! -e "$HOME/qiskit-aer-rocm" &&
unzip -n "$HOME/Descargas/qiskit-aer-rocm-main.zip" -d "$HOME" &&
toolbox create --release 45 --container aer-rocm-f45 &&
toolbox enter aer-rocm-f45
```

### Dentro de la Toolbx nueva

```bash
cd "$HOME/qiskit-aer-rocm-main" &&
bash compilar.sh
```

Ejecuta este comando una sola vez por compilación. El script completa las siete etapas de forma consecutiva. Puedes consultar el avance desde otra terminal con `tail -f "$HOME/qiskit-aer-rocm/compilacion.log"`. Compilar las plantillas de C++ y HIP puede llevar tiempo sin que Ninja imprima líneas nuevas.

**La compilación termina correctamente cuando aparece `Producto validado` y la ruta del wheel.** La línea `VALIDACIÓN COMPLETA` confirma las pruebas numéricas. A continuación se ejecuta la auditoría de bibliotecas y la verificación de integridad.

## 3. Qué construye el script

| Etapa | Operación |
|---|---|
| 1. Dependencias | Instala desde Fedora Git, CMake, Ninja, Clang de ROCm, HIP, rocThrust, rocPRIM, hipCUB, OpenMP, OpenBLAS, LAPACK, las cabeceras de Python y las dependencias de C++. |
| 2. GPU | Comprueba `rocminfo`, compila la sonda HIP y la enlaza con `libamdhip64`. Selecciona la primera GPU `gfx1201` visible e informa su índice y dirección PCI. |
| 3. Python | Crea dos entornos virtuales independientes. Prepara el compilador de paquetes en uno y las dependencias binarias de Qiskit en el otro. |
| 4. Fuentes | Clona la etiqueta de Aer, verifica el commit y aplica `fedora-rocm.patch` en la copia de trabajo. |
| 5. Wheel | Ejecuta el empaquetado de Aer con CMake, Ninja, C++17 y ROCm en modo Release. |
| 6. Validación | Instala el wheel desde almacenamiento local, ejecuta `pip check`, compara la extensión instalada con la del wheel por SHA-256 y ejecuta tres pruebas. |
| 7. Auditoría | Registra enlaces nativos, paquetes RPM y versiones, ejecuta `auditwheel show`, genera y comprueba el manifiesto SHA-256 y publica `producto/`. |

### Configuración que conviene mantener

- **Fuentes.** Aer 0.18.4 se fija en `75b0d8e308d001700e46617436c60f1d41be8378`. Para CPython 3.15 se construye el wheel de `dill` desde `e862cad2041c05f812791bb4998aa4ae5ba74fb3`. Los demás paquetes de ejecución se descargan como wheels con versiones fijadas.
- **Compiladores.** Fedora coloca HIP bajo `/usr` y Clang de ROCm en `/usr/lib64/rocm/llvm/bin`. El script identifica la ruta de `ocml.bc` desde el RPM. Conviene iniciar una sesión sin personalizaciones de compilador, sin un entorno Conda activo y sin `HSA_OVERRIDE_GFX_VERSION`.
- **Arquitectura.** Se establecen `AER_THRUST_BACKEND=ROCM` y `AER_ROCM_ARCH=gfx1201`. El parche usa las cabeceras rocThrust de Fedora, respeta el orden de búsqueda de las cabeceras de C++ y fija el estándar C++17 del módulo. Para cinco matrices de memoria compartida utiliza una capacidad constante de 32 entradas por bloque de hasta 1024 hilos, conservando `__shared__`. Si cambias de arquitectura GPU, revisa también este supuesto y la sonda.
- **Bibliotecas.** `DISABLE_CONAN=ON` selecciona los paquetes de desarrollo de Fedora. MPI y cuQuantum quedan desactivados. Los argumentos de CMake se transmiten mediante `CMAKE_ARGS`. Los RPM proceden de los repositorios activos de Fedora 45 y sus versiones se registran en cada construcción.
- **Varias GPU.** Comprueba la dirección PCI que imprime la sonda. Si necesitas limitar la visibilidad, configura `ROCR_VISIBLE_DEVICES` con el UUID de la GPU antes de ejecutar el script y conserva la misma selección al repetir las pruebas. Los índices se asignan dentro del conjunto visible.

## 4. Interpretar las pruebas

El validador exige que Aer informe el dispositivo y el método solicitados en los metadatos de cada resultado. Las simulaciones se ejecutan en doble precisión.

| Prueba | Criterio de aceptación |
|---|---|
| Grover, dos qubits | Una iteración sobre la solución `11` debe producir el vector de probabilidades `[0, 0, 0, 1]` en GPU. |
| Distribución de 12 qubits | Compara las 4096 probabilidades de CPU y GPU con `atol=1e-10` y `rtol=1e-8`. Comprueba también que la suma en GPU sea 1. |
| Matriz de densidad con ruido | Una inversión adicional con probabilidad 1/8 sobre el estado 1 debe producir `P(0)=0.125` y `P(1)=0.875` en GPU. |

La diferencia máxima CPU–GPU se imprime para inspección. Puede variar dentro de las tolerancias indicadas. Para trabajos de investigación, contrasta además una muestra de tus circuitos reales con una referencia de CPU.

## 5. Archivar y reinstalar

El nombre esperado es `producto/wheelhouse/qiskit_aer_gpu_rocm-0.18.4-cp315-cp315-linux_x86_64.whl`. Conserva **toda la carpeta `producto/`** para trasladar el entorno.

| Archivo o carpeta | Contenido |
|---|---|
| `wheelhouse/` | Aer ROCm, Qiskit y sus dependencias de ejecución. |
| `python-runtime.txt`, `python-version.txt`, `runtime-rpms.txt` | Versiones de Python y paquetes nativos para reinstalar. |
| `validar.py`, `seleccionar_gpu`, `validacion.txt` | Pruebas, sonda compilada y resultados. |
| `configuracion.txt`, `python-build.txt`, `fedora-build-rpms.txt`, `fedora-rocm.patch` | Parámetros, versiones y cambios aplicados al código fuente. |
| `auditwheel.txt`, `enlaces.txt` | Dependencias ELF y rutas observadas durante la construcción. |
| `Containerfile`, `SHA256SUMS` | Receta para Podman y manifiesto de integridad. |

Después de publicar el producto, el script retira sus fuentes temporales, caché y entornos virtuales. Conserva `compilacion.log` en la raíz. Si se interrumpe antes de publicar, muestra la ruta temporal para diagnóstico. Para repetir la construcción mueve primero el producto validado a un lugar seguro o extrae el ZIP en una carpeta vacía. El script evita sobrescribir un producto existente.

### Instalar en una Toolbx Fedora 45 limpia

Copia `producto/` conservando el permiso de ejecución de `seleccionar_gpu`. Abre una Toolbx de ejecución y sitúate dentro de esa carpeta. Elige un nombre de entorno virtual nuevo. DNF necesita los RPM de Fedora. La instalación de Python usa exclusivamente los wheels locales.

```bash
(
    set -euo pipefail
    test -e /run/.toolboxenv
    sha256sum -c SHA256SUMS
    mapfile -t rpms < runtime-rpms.txt
    sudo dnf install -y python3.15 python-pip-wheel "${rpms[@]}"
    entorno="$HOME/venvs/aer-rocm-315"
    test ! -e "$entorno"
    python3.15 -m venv "$entorno"
    "$entorno/bin/python" -m pip install --no-index --find-links="$PWD/wheelhouse" -r python-runtime.txt
    "$entorno/bin/python" -m pip check
    "$entorno/bin/python" -I "$PWD/validar.py"
)
```

Usa un entorno dedicado. Las distribuciones de Aer para CPU, CUDA y ROCm comparten el módulo `qiskit_aer`. Para ejecutar este ejemplo, permanece dentro de `producto/`.

```bash
source "$HOME/venvs/aer-rocm-315/bin/activate"
python - <<'PY'
import subprocess
from qiskit import QuantumCircuit
from qiskit_aer import AerSimulator

gpu = int(subprocess.check_output(["./seleccionar_gpu"], text=True))
circuito = QuantumCircuit(2)
circuito.h(0)
circuito.cx(0, 1)
circuito.measure_all()
sim = AerSimulator(method="statevector", device="GPU", precision="double")
res = sim.run(circuito, target_gpus=[gpu], shots=8192, seed_simulator=73).result()
print(res.get_counts())
print(res.results[0].metadata["device"])
PY
```

Espera únicamente `00` y `11` en proporciones cercanas al 50 %, y `GPU` como dispositivo. Pasa `target_gpus` a `run()` para seleccionar la Radeon en cada ejecución.

## 6. Portabilidad con Podman

La etiqueta `cp315-cp315-linux_x86_64` corresponde a CPython 3.15 convencional en Linux x86_64. El wheel enlaza con bibliotecas externas. Para una instalación nativa en otra distribución, verifica las versiones de glibc, libstdc++, HIP, OpenMP y BLAS registradas en los informes. La etiqueta no garantiza compatibilidad universal con Linux.

Para conservar el entorno de usuario de Fedora en otra distribución, crea una imagen OCI. El equipo de destino seguirá necesitando una GPU compatible, el controlador del kernel y acceso a los dispositivos. Ejecuta el siguiente bloque **en el anfitrión, fuera de Toolbx**, desde `producto/`. Comprueba el nodo de renderizado si tienes más de una Radeon.

```bash
(
    set -euo pipefail
    sha256sum -c SHA256SUMS
    imagen=localhost/qiskit-aer-rocm:0.18.4-cp315
    podman build -t "$imagen" -f Containerfile .
    render=""
    for nodo in /sys/class/drm/renderD*; do
        if [[ $(cat "$nodo/device/vendor") == 0x1002 && $(cat "$nodo/device/device") == 0x7550 ]]; then
            render="/dev/dri/${nodo##*/}"
            break
        fi
    done
    test -c /dev/kfd && test -c "$render" || exit 1
    podman run --rm --device=/dev/kfd --device="$render" --group-add keep-groups "$imagen"
    podman save --format oci-archive -o ../qiskit-aer-rocm.oci.tar "$imagen"
)
```

El ejemplo usa el identificador PCI AMD `1002:7550` y requiere un runtime compatible con `keep-groups`, como `crun`. La imagen ejecuta automáticamente la validación. Para trasladarla, copia el archivo OCI al destino, cárgalo con `podman load -i qiskit-aer-rocm.oci.tar` y repite la detección del nodo y la ejecución con Podman. Esta exportación es opcional.

## Referencias técnicas

[Qiskit Aer 0.18.4](https://github.com/Qiskit/qiskit-aer/tree/0.18.4) · [Compilación con ROCm](https://github.com/Qiskit/qiskit-aer/blob/0.18.4/CONTRIBUTING.md) · [AerSimulator](https://qiskit.github.io/qiskit-aer/stubs/qiskit_aer.AerSimulator.html) · [HIP y tamaño de onda](https://rocm.docs.amd.com/projects/HIP/en/docs-7.2.1/how-to/hip_cpp_language_extensions.html#warpsize) · [Toolbx](https://containertoolbx.org/) · [Podman](https://docs.podman.io/en/stable/markdown/podman-run.1.html) · [Etiquetas de compatibilidad de Python](https://packaging.python.org/en/latest/specifications/platform-compatibility-tags/)

## 7. Instalar el wheel en Fedora con virtualenv fuera de Toolbx

Cuando `compilar.sh` muestre **`Producto validado`**, escribe `exit` para salir de Toolbx. La carpeta `producto/` sigue disponible en tu directorio personal. Puedes usarla directamente para instalar Qiskit y Aer en un entorno independiente, sin volver a compilar.

### Preparar Fedora 45

Ejecuta los siguientes bloques en la misma terminal Bash del anfitrión. Ajusta `PRODUCTO` a la ruta que imprimió el script y elige una carpeta nueva para `ENTORNO`.

```bash
PRODUCTO="$HOME/qiskit-aer-rocm-main/producto"
ENTORNO="$HOME/Virtualenvs/quantum"

(cd "$PRODUCTO" && sha256sum -c SHA256SUMS)
```

Continúa solo si la verificación termina sin errores. **Este paso instala paquetes en Fedora.** Las bibliotecas de ROCm instaladas dentro de Toolbx quedan en el contenedor. Para ejecutar Aer fuera de él, instala las dependencias nativas que falten en el anfitrión. Revisa la lista que propone DNF antes de confirmar.

```bash
mapfile -t rpms < "$PRODUCTO/runtime-rpms.txt" &&
sudo dnf install python3.15 python3-virtualenv "${rpms[@]}"
```

### Crear el entorno e instalar Qiskit y Aer

El wheel requiere CPython 3.15. El siguiente bloque instala **Qiskit 2.6.2, Aer ROCm 0.18.4 y sus dependencias** desde `wheelhouse/` con las versiones registradas durante la compilación. Solo necesitas usar `sudo` para DNF.

```bash
if [[ -e "$ENTORNO" ]]; then
    echo "Ya existe $ENTORNO. Elige otra ruta para el entorno nuevo."
else
    mkdir -p "$(dirname "$ENTORNO")" &&
    /usr/bin/python3 -m virtualenv -p /usr/bin/python3.15 "$ENTORNO" &&
    "$ENTORNO/bin/python" -m pip install --no-index \
        --find-links="$PRODUCTO/wheelhouse" -r "$PRODUCTO/python-runtime.txt" &&
    "$ENTORNO/bin/python" -m pip check
fi
```

Evita instalar también `qiskit-aer` o `qiskit-aer-gpu` en este entorno. Ambas distribuciones comparten el módulo `qiskit_aer` con la versión ROCm.

### Verificar la Radeon y activar el entorno

Cuando `pip check` confirme que las dependencias están satisfechas, ejecuta las pruebas con el Python del nuevo entorno.

```bash
chmod u+x "$PRODUCTO/seleccionar_gpu" &&
"$ENTORNO/bin/python" -I "$PRODUCTO/validar.py"
```

Comprueba que la sonda identifique la RX 9070 XT como `gfx1201`, que Aer indique `device=GPU` en las pruebas de la Radeon y que aparezca **`VALIDACIÓN COMPLETA`**.

Para trabajar en una terminal nueva de Fedora, activa el entorno desde cualquier directorio. Si cambiaste la ruta de `ENTORNO`, usa esa misma ruta aquí.

```bash
source "$HOME/Virtualenvs/quantum/bin/activate"
```

Ejecuta tus programas con `python`. Al terminar, escribe `deactivate`.
