"""Pruebas de aceptación reproducibles para Qiskit Aer con ROCm."""
from importlib.metadata import version
from pathlib import Path
import subprocess

import numpy as np
import qiskit_aer
from qiskit import QuantumCircuit
from qiskit_aer import AerSimulator
from qiskit_aer.noise import NoiseModel, pauli_error


def probabilidades(circuito, metodo, dispositivo, indice, ruido=None):
    opciones = {"method": metodo, "device": dispositivo, "precision": "double"}
    # Aer 0.18.4 acepta target_gpus en run(), no en el constructor.
    ejecucion = {"target_gpus": [indice]} if dispositivo == "GPU" else {}
    if ruido is not None:
        opciones["noise_model"] = ruido
    sim = AerSimulator(**opciones)
    salida = sim.run(circuito, shots=1, seed_simulator=73, **ejecucion).result()
    if not salida.results:
        raise RuntimeError(f"Aer no devolvió experimentos: {salida.status}")
    if not salida.success or not salida.results[0].success:
        raise RuntimeError(f"Simulación fallida: {salida.status}, {salida.results[0].status}")
    metadata = salida.results[0].metadata
    if metadata.get("device") != dispositivo or metadata.get("method") != metodo:
        raise RuntimeError(f"Ejecución distinta a la solicitada: {metadata}")
    print(f"  Aer confirmó device={dispositivo}, method={metodo}")
    return np.asarray(salida.data(0)["p"], dtype=float)


def probar():
    # El proceso hijo y Aer heredan la misma visibilidad de GPU.
    sonda = Path(__file__).resolve().with_name("seleccionar_gpu")
    indice = int(subprocess.check_output([sonda], text=True).strip())
    print(f"Qiskit {version('qiskit')}, Aer ROCm {version('qiskit-aer-gpu-rocm')}")
    print(f"Módulo instalado: {qiskit_aer.__file__}")
    dispositivos = AerSimulator().available_devices()
    print(f"Dispositivos de Aer: {dispositivos}. Índice HIP elegido: {indice}")
    if "GPU" not in dispositivos:
        raise RuntimeError("Aer no anuncia el dispositivo GPU.")

    # Una iteración de Grover, oráculo CZ que marca |11>.
    grover = QuantumCircuit(2)
    grover.h([0, 1])
    grover.cz(0, 1)
    grover.h([0, 1])
    grover.x([0, 1])
    grover.cz(0, 1)
    grover.x([0, 1])
    grover.h([0, 1])
    grover.save_probabilities(label="p")
    print("Grover ideal con solución 11")
    p = probabilidades(grover, "statevector", "GPU", indice)
    np.testing.assert_allclose(p, [0, 0, 0, 1], rtol=0, atol=1e-10)
    print(f"  P(11) = {p[3]:.12f}")

    # Muchas amplitudes distintas: incluye rotaciones complejas y entrelazamiento.
    n = 12
    circuito = QuantumCircuit(n)
    for capa in range(3):
        for q in range(n):
            circuito.ry(0.17 * (1 + q + capa), q)
            circuito.rz(0.11 * (1 + q * (1 + capa)), q)
        for q in range(capa % 2, n - 1, 2):
            circuito.cx(q, q + 1)
    circuito.save_probabilities(label="p")
    print("Distribución de 12 qubits, 4096 probabilidades")
    cpu = probabilidades(circuito, "statevector", "CPU", indice)
    gpu = probabilidades(circuito, "statevector", "GPU", indice)
    np.testing.assert_allclose(gpu, cpu, rtol=1e-8, atol=1e-10)
    np.testing.assert_allclose(gpu.sum(), 1, rtol=0, atol=1e-10)
    print(f"  Máxima diferencia absoluta GPU–CPU = {np.max(np.abs(gpu-cpu)):.3g}")

    # X ideal prepara |1>. Un segundo X por ruido devuelve |0> con p=1/8.
    ruido = NoiseModel()
    ruido.add_all_qubit_quantum_error(pauli_error([("X", 0.125), ("I", 0.875)]), ["x"])
    mixto = QuantumCircuit(1)
    mixto.x(0)
    mixto.save_probabilities(label="p")
    print("Matriz de densidad con canal de inversión de bit")
    p = probabilidades(mixto, "density_matrix", "GPU", indice, ruido)
    np.testing.assert_allclose(p, [0.125, 0.875], rtol=0, atol=1e-10)
    print(f"  P(0) = {p[0]:.12f}, P(1) = {p[1]:.12f}")
    print("VALIDACIÓN COMPLETA")


if __name__ == "__main__":
    probar()
