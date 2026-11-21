On Linux x86-64, build with `make -C tools/debugger` and run `tools/debugger/lo-debug ./program` to step through a single-threaded executable using `stepi` or `si [N]`.
Use `pc`, `continue`, `help`, and `quit` to control the session, and run `make -C tools/debugger test` for the integration tests.
