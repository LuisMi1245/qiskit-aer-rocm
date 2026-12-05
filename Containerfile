FROM registry.fedoraproject.org/fedora:45
ARG PY_VER=3.15
COPY runtime-rpms.txt /tmp/runtime-rpms.txt
RUN dnf -y install "python${PY_VER}" python-pip-wheel $(cat /tmp/runtime-rpms.txt) && dnf clean all
COPY wheelhouse/ /tmp/ruedas/
COPY python-runtime.txt /tmp/python-runtime.txt
RUN python${PY_VER} -m venv /opt/aer && /opt/aer/bin/python -m pip install --no-index --find-links=/tmp/ruedas -r /tmp/python-runtime.txt && /opt/aer/bin/python -m pip check && rm -r /tmp/ruedas
COPY seleccionar_gpu validar.py /opt/pruebas/
RUN chmod 755 /opt/pruebas/seleccionar_gpu
ENV PATH=/opt/aer/bin:$PATH
CMD ["/opt/aer/bin/python", "/opt/pruebas/validar.py"]
