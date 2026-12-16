# Build unmodified FreeRTOS-Kernel (GCC/ARM_CM3/port.c) for Legv7 Radix-Embedded3 MCU SoC
# Usage:
#   $env:FREERTOS_KERNEL_DIR = "path/to/FreeRTOS-Kernel"  # defaults to ./FreeRTOS-Kernel
#   $env:ARM_GCC_BIN         = "path/to/arm-none-eabi/bin" # optional if arm-none-eabi-gcc is on PATH
#   powershell -ExecutionPolicy Bypass -File build.ps1

$ErrorActionPreference = "Stop"
$appDir = $PSScriptRoot
$kernel = if ($env:FREERTOS_KERNEL_DIR) { $env:FREERTOS_KERNEL_DIR } else { Join-Path $appDir "FreeRTOS-Kernel" }
$gcc    = if ($env:ARM_GCC_BIN) { Join-Path $env:ARM_GCC_BIN "arm-none-eabi-gcc" } else { "arm-none-eabi-gcc" }
$size   = if ($env:ARM_GCC_BIN) { Join-Path $env:ARM_GCC_BIN "arm-none-eabi-size" } else { "arm-none-eabi-size" }
$objcpy = if ($env:ARM_GCC_BIN) { Join-Path $env:ARM_GCC_BIN "arm-none-eabi-objcopy" } else { "arm-none-eabi-objcopy" }
$out    = Join-Path $appDir "build"
New-Item -ItemType Directory -Force -Path $out | Out-Null

if (-not (Test-Path (Join-Path $kernel "tasks.c"))) {
    throw "FreeRTOS-Kernel not found at '$kernel'. Clone https://github.com/FreeRTOS/FreeRTOS-Kernel (V11.1.0) or set FREERTOS_KERNEL_DIR."
}

$cflags = @(
    "-mcpu=cortex-m3", "-mthumb", "-O2", "-g", "-ffreestanding", "-mno-unaligned-access",
    "-fno-unwind-tables", "-fno-asynchronous-unwind-tables", "-ffunction-sections", "-fdata-sections",
    "-Wall", "-I$appDir", "-I$kernel/include", "-I$kernel/portable/GCC/ARM_CM3"
)

$srcs = @(
    "$kernel/tasks.c", "$kernel/queue.c", "$kernel/list.c",
    "$kernel/portable/MemMang/heap_4.c", "$kernel/portable/GCC/ARM_CM3/port.c",
    "$appDir/main.c", "$appDir/startup.c"
)

$objs = @()
foreach ($s in $srcs) {
    $o = Join-Path $out ([IO.Path]::GetFileNameWithoutExtension($s) + ".o")
    $extra = @()
    if ($s -like "*startup.c") { $extra = @("-fno-tree-loop-distribute-patterns") }
    & $gcc @cflags @extra -c $s -o $o
    if ($LASTEXITCODE -ne 0) { throw "Compile failed: $s" }
    $objs += $o
}

& $gcc -mcpu=cortex-m3 -mthumb -nostdlib -T "$appDir/link.ld" "-Wl,--gc-sections" "-Wl,-Map=$out/fw.map" @objs -lgcc -o "$out/fw.elf"
if ($LASTEXITCODE -ne 0) { throw "Link failed" }

& $size "$out/fw.elf"
& $objcpy -O binary "$out/fw.elf" "$out/fw.bin"
python "$appDir/mkhex.py" "$out/fw.bin" "$appDir/fw_even.hex" "$appDir/fw_odd.hex" 4096
