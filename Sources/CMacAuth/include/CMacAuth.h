#ifndef CMACAUTH_H
#define CMACAUTH_H

#include <stddef.h>
#include <stdint.h>

#ifdef __APPLE__
int ippm_run_authorized(
    const char *tool_path,
    const char *payload,
    const char *prompt,
    char *output_buf,
    size_t output_cap,
    int32_t *out_status
);
#endif

#endif
