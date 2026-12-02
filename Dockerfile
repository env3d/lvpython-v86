FROM alpine:latest AS builder

RUN apk add --no-cache \
    bash \
    build-base \
    git \
    libffi-dev \
    linux-headers \
    pkgconfig \
    py3-pip \
    python3 \
    readline-dev && \
    pip install --no-cache-dir --break-system-packages pycparser

WORKDIR /src

# Clone lv_micropython and recursively initialize all submodules (including LVGL)
RUN git clone --depth 1 --recurse-submodules --shallow-submodules https://github.com/lvgl/lv_micropython.git .

# Patch lv_conf.h / lv_conf_template.h if present to use /dev/fb0 + evdev instead of SDL2
RUN LV_CONF=$(find . -maxdepth 5 \( -name "lv_conf.h" -o -name "lv_conf_template.h" \) | head -n 1) && \
    if [ -n "$LV_CONF" ]; then \
        echo "Found LVGL config: $LV_CONF"; \
        TARGET_CONF="$LV_CONF"; \
        if [ "$(basename "$LV_CONF")" = "lv_conf_template.h" ]; then \
            TARGET_CONF="$(dirname "$(dirname "$LV_CONF")")/lv_conf.h"; \
            cp "$LV_CONF" "$TARGET_CONF"; \
            sed -i 's/^#if 0.*/#if 1/' "$TARGET_CONF"; \
        fi; \
        sed -i 's/#define LV_USE_SDL .*/#define LV_USE_SDL 0/' "$TARGET_CONF"; \
        sed -i 's/#define LV_USE_LINUX_FBDEV .*/#define LV_USE_LINUX_FBDEV 1/' "$TARGET_CONF"; \
        sed -i 's/#define LV_USE_EVDEV .*/#define LV_USE_EVDEV 1/' "$TARGET_CONF"; \
    else \
        echo "No lv_conf file found; relying on CFLAGS_EXTRA"; \
    fi

# Build MicroPython cross-compiler and the LVGL Unix variant
RUN make -C mpy-cross -j"$(nproc)" && \
    make -C ports/unix -j"$(nproc)" \
        VARIANT=lvgl \
        MICROPY_PY_BTREE=0 \
        MICROPY_PY_SDL=0 \
        CFLAGS_EXTRA="-DLV_USE_SDL=0 -DLV_USE_LINUX_FBDEV=1 -DLV_USE_EVDEV=1"

# Strip binary and inspect exported lvgl symbols & variant manifest
RUN strip ports/unix/build-lvgl/micropython && \
    cp ports/unix/build-lvgl/micropython /lvpython && \
    chmod +x /lvpython && \
    ls -la ports/unix/variants/lvgl && \
    /lvpython -c "import lvgl as lv; print(dir(lv)[:30])"

# Export stage: contains only /lvpython for clean extraction
FROM scratch AS export
COPY --from=builder /lvpython /lvpython
