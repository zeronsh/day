void own_library_ends(void);
__attribute__((destructor)) static void unload(void) { own_library_ends(); }
