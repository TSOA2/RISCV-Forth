# RISCV Forth

Forth machine designed for the rv64gc architecture. So far, it can run on the
QEMU virtual machine, and communicates via the serial port. The interpreter is
meant to bootstrap itself, so first it loads the "preamble", which defines
words and control structures, and will eventually reimplement the interpreter
(this is still a far work in progress).  

## Building & Running
 - `make all` to build the kernel.
 - `make run` to build the kernel and run QEMU.  
 - `make debug` to build, and run QEMU with the debug port open.
 - `make gdb` to launch GDB and connect to the QEMU debug port.


## Author & Credit
Made by TSOA2, 2026. The threaded mechanics of the interpreter were inspired by
Jonesforth, but not all words are guaranteed to have the same effect and
implementation. No AI was used in this project.
