# Third-Party Notice for Pre-Built FreeRTOS Demo Hex Images

The pre-built ROM bank images `fw_even.hex` and `fw_odd.hex` in this directory are compiled from:
- Clean-room Leg RISC Open Source Project board-support & torture-test sources (`startup.c`, `main.c`, `FreeRTOSConfig.h`, `link.ld`) under `Apache-2.0`; and
- Unmodified upstream **FreeRTOS-Kernel V11.1.0** (`tasks.c`, `queue.c`, `list.c`, `portable/MemMang/heap_4.c`, `portable/GCC/ARM_CM3/port.c`), copyright Amazon.com, Inc. or its affiliates, licensed under the **MIT License** (`https://github.com/FreeRTOS/FreeRTOS-Kernel/blob/V11.1.0/LICENSE.md`).

To rebuild `fw_even.hex` and `fw_odd.hex` from unmodified FreeRTOS-Kernel source, run `build.ps1`.
