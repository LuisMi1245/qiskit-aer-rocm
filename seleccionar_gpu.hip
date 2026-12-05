// Comprueba una escritura real en la dGPU y devuelve su índice en la enumeración HIP actual.
#include <hip/hip_runtime.h>
#include <cstdio>
#include <cstdlib>
#include <string>

static void comprobar(hipError_t estado, const char *accion) {
    if (estado != hipSuccess) {
        std::fprintf(stderr, "%s: %s\n", accion, hipGetErrorString(estado));
        std::exit(1);
    }
}

__global__ void escribir(int *valor) { *valor = 9070; }

int main() {
    int total = 0;
    comprobar(hipGetDeviceCount(&total), "Enumerar GPU con HIP");
    int elegida = -1;
    for (int i = 0; i < total; ++i) {
        hipDeviceProp_t info{};
        comprobar(hipGetDeviceProperties(&info, i), "Leer propiedades de GPU");
        std::string objetivo(info.gcnArchName);
        objetivo = objetivo.substr(0, objetivo.find(':'));
        char pci[32]{};
        comprobar(hipDeviceGetPCIBusId(pci, sizeof(pci), i), "Leer dirección PCI");
        std::fprintf(stderr, "HIP %d | %s | %s | PCI %s\n", i, info.name, info.gcnArchName, pci);
        if (elegida < 0 && objetivo == "gfx1201") elegida = i;
    }
    if (elegida < 0) {
        std::fprintf(stderr, "HIP no enumeró ninguna gfx1201. Revisa permisos y filtros de GPU.\n");
        return 1;
    }
    comprobar(hipSetDevice(elegida), "Seleccionar gfx1201");
    int *remoto = nullptr;
    int local = 0;
    comprobar(hipMalloc(reinterpret_cast<void **>(&remoto), sizeof(local)), "Reservar memoria");
    escribir<<<1, 1>>>(remoto);
    comprobar(hipGetLastError(), "Lanzar kernel gfx1201");
    comprobar(hipDeviceSynchronize(), "Esperar al kernel");
    comprobar(hipMemcpy(&local, remoto, sizeof(local), hipMemcpyDeviceToHost), "Leer resultado");
    comprobar(hipFree(remoto), "Liberar memoria");
    if (local != 9070) {
        std::fprintf(stderr, "El kernel devolvió %d. Se esperaba 9070.\n", local);
        return 1;
    }
    std::fprintf(stderr, "Kernel HIP correcto en gfx1201 (índice %d).\n", elegida);
    std::printf("%d\n", elegida);
}
