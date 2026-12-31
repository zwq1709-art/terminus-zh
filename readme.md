# Terminus

Terminus uses the Apple Neural Engine (ANE) to establish kernel access on iOS
27.0 through 27.2.1. It selects exact machine/build offsets and verifies them
against the live ANE architecture. Compatible targets create
one persistent socket, so later reads and writes load no ANE models. Terminus
has no dependency on another kernel-access project. iOS 26.x and iOS 18.x are
not susceptible to this bug.

The Terminus app contains two actions. `KRW POC` initializes and verifies the
kernel primitive. `REMOTECALL` initializes the same primitive and installs the
SpringBoard RemoteCall demonstration.

## Device support

The app selects one row from [offsets.c](sources/kaslr/offsets.c) using the
running machine identifier and OS build. The exact kernelcache must still
match the running kernel before KASLR recovery starts. Unknown pairs fail
before the first ANE model load.

Supported rows are grouped by build:

- `24A437`: iPhone13,1, iPhone14,3, iPhone16,2, iPhone17,1
- `24A446`: iPad14,5; iPhone12,8; iPhone13,1/3/4; iPhone14,2/3/7;
  iPhone15,2/4; iPhone16,1/2; iPhone17,1/3/5; iPhone18,1/2/4;
  iPhone19,2/3
- `24A94232` and `24A94425`: iPhone19,4
- `24B119`: iPhone12,1; iPhone14,4; iPhone15,2; iPhone18,3
- `24B156`: iPad16,1; iPad17,1; iPhone12,1/3/5/8; iPhone14,5;
  iPhone15,2/3; iPhone16,1; iPhone18,1/2/3/4
- `24B91034`: iPhone19,4

The live ANE subtype and the selected driver geometry choose one sealed model
set. Each row includes the kernel ranges, socket globals, and RemoteCall
layout used for that exact build.

[target.m](sources/krw/target.m) contains the byte offsets and model identity
for each ANE carrier. Terminus checks the complete model length and SHA-256
before it uses those offsets.

## ANE parser bug

ANE models describe their inputs and outputs as numbered planes. As of iOS
27.2.1, the HWX parser trusted the plane ID supplied by each `PlanarMap`
through property `0x581`, even though only values 0 through 3 were valid. It
then used that number as an index into temporary stack and heap tables. A much
larger ID could therefore make the parser read or overwrite 32-bit values
outside those tables.

Terminus arranges otherwise valid HWX graphs so those misplaced writes become
useful zero and unsigned-max kernel stores. It combines them with a normal
kernel copyout path to provide the read/write primitive below.

Apple fixed the issue in iOS 27.3 beta 1 (`24C5037i`) by rejecting plane IDs
above 3 before they reach the vulnerable code.

## Primitive

ANE redirects a `host_statistics64` cache for temporary reads and composes
kernel writes. It restores the cache before it returns. The public API in
[krw.h](sources/krw/krw.h) exposes initialization, deinitialization, one buffer
read, and one aligned 64-bit write. Reads accept unaligned ranges across kernel
pages. The caller supplies a mapped kernel address.

Supported 39-bit and 42-bit targets use ANE during `krw_init` to inspect the
process, page tables and socket, then create a persistent socket carrier.
Terminus closes the temporary read session and waits for ANE to stop. Each
later socket operation copies at most eight bytes within one 16 KiB kernel
page. Word writes use readback and attempt restoration on failure. The 42-bit
path preserves each live pointer's four-bit memory tag. Every target refuses
RemoteCall if the socket did not become active. `krw_deinit` restores the
socket queue and releases the sockets, mapping and locked page.

An iPhone 11 Pro Max on `24B156` passed cold and repeated launches, socket
read/write activation, and background cleanup with its selected offsets row.

### How the stable carrier works

During `krw_init`, ANE finds the app's socket and the kernel address that
maps the same physical memory as one locked 16 KiB app page. The app puts a
synthetic `mbuf` header, the metadata for a socket message, on that page.
One ANE write points the kernel-owned receive queue's tail at this header.
Terminus then stops ANE.

For each chunk, the app sets the header's data address to a mapped kernel
address supplied by the caller. `recv(MSG_PEEK)` copies up to eight bytes
from that address; `send` copies up to eight bytes to it. Writes are read
back, with a restore attempt on failure. `krw_deinit` restores the queue,
closes the sockets, and unlocks and unmaps the page.

## RemoteCall

The app's RemoteCall action calls `getpid` inside SpringBoard and checks the
returned process ID. It then displays a bouncing Terminus icon over SpringBoard
as a visible proof. The icon remains active after Terminus exits. Both address
modes use only the socket after initialization. Before exit, Terminus calls XNU
with a null exception port and verifies that every selected action entry has a
zero port.

An iPhone 11 Pro Max (`iPhone12,5`) on `24B156` returned SpringBoard PID 37,
displayed the bouncing Terminus icon, restored the original thread state,
stopped KRW, and exited with status 0. SpringBoard kept PID 37 and no new panic
followed.

Perform a full reboot before each RemoteCall run.

## KASLR slide recovery

Terminus recovers the slide from freed kernel-stack pages. A truncated
LZFSE `bvxn` stream makes a sandboxed compressed-file read return pages that
the decompressor did not initialize. The resolver grooms freed kernel stacks,
recognizes frame chains, and votes their saved return addresses against the
exact kernelcache. It publishes a slide only when the leading vote has at
least 12 distinct return addresses and twice the runner-up's support.

On a cold run, `libgrabkernel2` downloads and caches the exact kernelcache.
Terminus checks `kern.version`, then applies the matching offsets row to the
recovered slide.

The LZFSE disclosure is fixed in iOS 27.3. Terminus's supported 27.0 through
27.2.1 builds remain in range; a fixed build fails closed after the trigger
stops returning pages.


## Credits

- [0xjohnny](https://x.com/0xjohnny) for developing the ANE kernel exploit.
- [@ecc521](https://x.com/ecc521) for the freed-page KASLR slide resolver.
- [forcequit](https://x.com/forcequitOS) for the RemoteCall work.
- [htrowii](https://x.com/htrowii) for ANE research that helped exploit the
  bug.
- [weezerOSINT](https://x.com/weezerOSINT) for facilitating the team effort
  and creating [Zword](https://github.com/sai2fast/zword), used for high-speed
  reverse engineering.

### Additional credits

- [libgrabkernel2](https://github.com/alfiecg24/libgrabkernel2) by
  [Alfie CG](https://github.com/alfiecg24) for exact-build kernelcache
  downloading.
- [XPF](https://github.com/opa334/XPF) by opa334.
- [darksword-kexploit-fun](https://github.com/wh1te4ever/darksword-kexploit-fun)
  by wh1te4ever.
- [Dopamine](https://github.com/opa334/Dopamine) by opa334.
- [libkrw](https://github.com/Siguza/libkrw) by Siguza.

## License

Terminus is licensed under the GNU General Public License 3.0, with exceptions to [Dopamine](https://github.com/opa334/Dopamine) and any **open-source, MIT licensed** forks derived from Dopamine.
