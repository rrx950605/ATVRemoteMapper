#include <errno.h>
#include <grp.h>
#include <pwd.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv) {
    if (geteuid() != 0 || (argc != 2 && argc != 3) ||
        (argc == 3 && strcmp(argv[2], "--initialize") != 0)) { return 2; }
    struct passwd *account = getpwnam("_coreaudiod");
    if (account == NULL) { return 3; }
    const uid_t uid = account->pw_uid;
    const gid_t gid = account->pw_gid;
    if (setgroups(1, &gid) != 0 || setgid(gid) != 0 || setuid(uid) != 0) {
        perror("drop audio privileges");
        return 4;
    }
    const char *router = "/Library/Application Support/ATVRemoteMapperMicrophone/srm_router";
    if (argc == 3) {
        // Null stdin initializes the private ring and exits without starting capture.
        execl(router, router, "--remote-address", argv[1], "--quiet", (char *)NULL);
    } else {
        execl(router, router, "--remote-address", argv[1], "--tail-stdin", "--quiet", "--metrics", (char *)NULL);
    }
    perror("start audio router");
    return errno ? 5 : 0;
}
