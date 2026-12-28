# Menuet64 private execution adapter

Menuet64 is available for personal and educational use under its own license; commercial use requires contacting the author, and redistribution/reverse engineering are restricted. See the [official license](https://www.menuetos.net/m64l.txt) and [download page](https://www.menuetos.net/download.htm). No OS image is stored in this repository, fetched by CI, published as an artifact, or shared. The user must obtain it directly after accepting the terms. This adapter uses only the public [application ABI](https://www.menuetos.net/e64.asm) and [syscall reference](https://www.menuetos.net/sys64.txt).

## Procedure (not yet verified on a live Menuet64 guest)

1. Compile the original NanoBench app with the workflow or these commands from repository root:
   ```sh
   as --64 benchmarks/menuet64/app.S -o /tmp/menuet-app.o
   as --64 benchmarks/x86/work64.S -o /tmp/menuet-work.o
   ld -m elf_x86_64 -T benchmarks/menuet64/app.ld /tmp/menuet-app.o /tmp/menuet-work.o -o /tmp/menuet-app.elf
   objcopy -O binary /tmp/menuet-app.elf /tmp/NANOBEN
   ```
2. On your own machine, record SHA-256 of the authentic OS image and the NanoBench app. Work only with a **private disposable copy** of the image that you are allowed to use. Copy NANOBEN into its FAT file system using mtools (or Menuet's file manager). For each independent boot, use a fresh working copy without NBENCH.BIN.
3. Launch the application manually in Menuet64. It writes NBENCH.BIN to /fd/1 and asks the OS to flush the floppy cache. The application exits; an error is signalled on the debug board. Export only NBENCH.BIN from the private copy, not the OS image. Wait for writes to finish before shutting down QEMU.
4. Repeat on at least five independent boots, maintaining the same CPU, RAM, QEMU version and virtual clock settings. The starting comparative profile is qemu-system-x86_64, pc-q35-8.2, Westmere, 1 vCPU, 256 MiB, TCG wall (or separately icount). See Menuet's official QEMU guidance. Do not compare to another clock model. Physical TSC requires a separate profile.
5. Supply a metadata JSON with version, original_image_sha256, application_sha256, machine, cpu, clock_model (tcg-wall/tcg-icount/physical-tsc), qemu_version, and an array of distinct boot_ids. Run:
   ```sh
   python3 benchmarks/menuet64/collect.py --metadata provenance.json --output menuet.json boot1.bin boot2.bin boot3.bin boot4.bin boot5.bin
   ```

Only the new benchmark application and numerical output are eligible for CI artifacts. The collector validates CPL3, positive elapsed timestamps, and every workload checksum. The output is marked user-attested data, not a CI-verified boot. No speed claim until the guest has been run.

## Paired private campaign against the same bare-metal reference

On Linux with QEMU and mtools installed, `private_campaign.py` automates alternating bare/Menuet rounds on the same host, Q35/Westmere/256 MiB/one vCPU. It starts the Menuet graphical guest manually (you launch NANOBEN and close QEMU after the report is flushed), copies only numerical data, verifies the original input hashes are unchanged, and removes all temporary guest images. It must not be used on an image unless the license permits this private copy and execution. CI tests the collector and the QEMU device configuration with a blank disk, never with MenuetOS. The actual Menuet boot is still user-attested/unverified.

Build the matched bare ELF from the repository root:

```sh
as --64 benchmarks/x86/start.S -o /tmp/nb-start.o
as --64 benchmarks/x86/work64.S -o /tmp/nb-work64.o
ld -m elf_x86_64 -T benchmarks/x86/link.ld /tmp/nb-start.o /tmp/nb-work64.o -o /tmp/nb-bare.elf
python3 benchmarks/menuet64/private_campaign.py --image /path/to/authorized-menuet.img --app /tmp/NANOBEN --bare /tmp/nb-bare.elf --version YOUR_VERSION --rounds 6 --clock wall --output menuet-paired.json --private-license
```

Run `--clock icount` separately if the guest supports it. Do not mix the results. Only share the numerical JSON if authorized; never upload the image. Existing compute comparisons have different guest devices/privilege and are not an isolated kernel-overhead measure.
