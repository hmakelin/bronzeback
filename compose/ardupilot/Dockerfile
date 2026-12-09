FROM debian:trixie-slim

# TODO: custom python wheel for vtk which supports fisheye distortion,
# install before setting up ardupilot
ARG DEBIAN_FRONTEND=noninteractive
ARG ARDUPILOT_REF=Plane-4.7.2
ARG ARDUPILOT_UID=1000
ARG ARDUPILOT_GID=1000

RUN apt-get update \
    && apt-get install --no-install-recommends --yes \
        ca-certificates git lsb-release sudo tzdata \
    && groupadd --gid "${ARDUPILOT_GID}" ardupilot \
    && useradd --create-home --uid "${ARDUPILOT_UID}" --gid "${ARDUPILOT_GID}" \
        --shell /bin/bash ardupilot \
    && usermod -a -G video ardupilot \
    && printf 'ardupilot ALL=(ALL) NOPASSWD:ALL\n' > /etc/sudoers.d/ardupilot \
    && chmod 0440 /etc/sudoers.d/ardupilot \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /opt/ardupilot
RUN git clone --branch "${ARDUPILOT_REF}" --depth 1 --recurse-submodules \
        --shallow-submodules https://github.com/ArduPilot/ardupilot.git . \
    && chown -R ardupilot:ardupilot /opt/ardupilot

USER ardupilot

# Install fork of MAVProxy which includes map3d down view with v4l2loopback
# Do before running the ArduPilot environment setup script
# Create the venv-ardupilot environment manually (normally would be created by
# by the environment setup script)
RUN sudo apt update \
    && sudo apt install --no-install-recommends --yes python3 python3-pip python3-venv \
    && python3 -m venv /home/ardupilot/venv-ardupilot \
    && . /home/ardupilot/venv-ardupilot/bin/activate \
    && python -m pip install "git+https://github.com/hmakelin/MAVProxy.git@configurable-camera#egg=MAVProxy[map3d-video]" \
    && sudo apt-get clean \
    && sudo rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

RUN SKIP_AP_EXT_ENV=1 \
    SKIP_AP_GRAPHIC_ENV=0 \
    SKIP_AP_COV_ENV=1 \
    SKIP_AP_GIT_CHECK=1 \
    DO_AP_STM_ENV=0 \
    DO_PYTHON_VENV_ENV=1 \
    AP_DOCKER_BUILD=1 \
    USER=ardupilot \
    Tools/environment_install/install-prereqs-ubuntu.sh -y \
    && . /home/ardupilot/venv-ardupilot/bin/activate \
    && ./waf configure --board sitl \
    && ./waf plane \
    && sudo apt-get clean \
    && sudo rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

ENV PATH="/home/ardupilot/venv-ardupilot/bin:/opt/ardupilot/Tools/autotest:${PATH}"
ENV DISPLAY=:0
ENV XDG_RUNTIME_DIR=/tmp/ardupilot-runtime

USER root
COPY entrypoint /usr/local/bin/ardupilot-sitl
COPY auto-takeoff.py /usr/local/lib/bronzeback/auto-takeoff.py
COPY ekf3.parm /usr/local/share/bronzeback/ardupilot-ekf3.parm
RUN chmod 755 /usr/local/bin/ardupilot-sitl /usr/local/lib/bronzeback/auto-takeoff.py \
    && install -d -o ardupilot -g ardupilot \
        /var/lib/ardupilot /tmp/ardupilot-runtime

USER ardupilot
WORKDIR /opt/ardupilot
ENTRYPOINT ["/usr/local/bin/ardupilot-sitl"]
