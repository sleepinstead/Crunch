// C interface to crunch-core (ffi/src/lib.rs). Strings returned here are freed with
// crunch_string_free.
#pragma once

char *crunch_start(const char *data_dir);
void crunch_stop(void);
char *crunch_data_dir(void);
char *crunch_import_folder(const char *folder);
char *crunch_verify_update(const char *path, const char *signature, const char *public_key, const char *version);
void crunch_string_free(char *s);
