#ifdef __APPLE__
#include "CMacAuth.h"
#include <Security/Authorization.h>
#include <Security/AuthorizationTags.h>
#include <stdio.h>
#include <string.h>

int ippm_run_authorized(
    const char *tool_path,
    const char *payload,
    const char *prompt,
    char *output_buf,
    size_t output_cap,
    int32_t *out_status
) {
    if (out_status) *out_status = 0;
    if (output_buf && output_cap > 0) output_buf[0] = '\0';
    if (!tool_path || !payload || !prompt) return -1;

    AuthorizationRef auth = NULL;
    OSStatus status = AuthorizationCreate(NULL, NULL, kAuthorizationFlagDefaults, &auth);
    if (status != errAuthorizationSuccess || !auth) {
        if (out_status) *out_status = (int32_t)status;
        return 1;
    }

    AuthorizationItem right_item = { kAuthorizationRightExecute, 0, NULL, 0 };
    AuthorizationRights rights = { 1, &right_item };
    AuthorizationItem env_item = { kAuthorizationEnvironmentPrompt, strlen(prompt), (void *)prompt, 0 };
    AuthorizationEnvironment env = { 1, &env_item };
    AuthorizationFlags flags = kAuthorizationFlagDefaults
        | kAuthorizationFlagInteractionAllowed
        | kAuthorizationFlagExtendRights
        | kAuthorizationFlagPreAuthorize;

    status = AuthorizationCopyRights(auth, &rights, &env, flags, NULL);
    if (status != errAuthorizationSuccess) {
        if (out_status) *out_status = (int32_t)status;
        AuthorizationFree(auth, kAuthorizationFlagDefaults);
        return 1;
    }

    char *argv[] = { (char *)payload, NULL };
    FILE *pipe = NULL;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    status = AuthorizationExecuteWithPrivileges(auth, tool_path, kAuthorizationFlagDefaults, argv, &pipe);
#pragma clang diagnostic pop

    if (status != errAuthorizationSuccess) {
        if (out_status) *out_status = (int32_t)status;
        AuthorizationFree(auth, kAuthorizationFlagDefaults);
        return 1;
    }

    if (pipe) {
        if (output_buf && output_cap > 1) {
            size_t total = 0;
            while (total + 1 < output_cap) {
                size_t n = fread(output_buf + total, 1, output_cap - 1 - total, pipe);
                if (n == 0) break;
                total += n;
            }
            output_buf[total] = '\0';
        } else {
            char discard[256];
            while (fread(discard, 1, sizeof(discard), pipe) > 0) {}
        }
        fclose(pipe);
    }

    AuthorizationFree(auth, kAuthorizationFlagDefaults);
    return 0;
}
#endif
