// C macros for Darwin ancillary messages and device ioctls are unavailable in Swift.
#include "Bridge.h"
#include <sys/socket.h>
#include <sys/disk.h>
#include <sys/ioctl.h>
#include <errno.h>
#include <string.h>

int receiveDevice(int socket) {
    char byte;
    struct iovec vec = { &byte, 1 };
    union { struct cmsghdr align; char data[CMSG_SPACE(sizeof(int))]; } buf = {0};
    struct msghdr msg = { .msg_iov = &vec, .msg_iovlen = 1,
        .msg_control = buf.data, .msg_controllen = sizeof(buf.data) };
    ssize_t n;
    do { n = recvmsg(socket, &msg, 0); } while (n < 0 && errno == EINTR);
    struct cmsghdr *h = CMSG_FIRSTHDR(&msg);
    if (n != 1 || (msg.msg_flags & MSG_CTRUNC) || !h ||
        h->cmsg_level != SOL_SOCKET || h->cmsg_type != SCM_RIGHTS ||
        h->cmsg_len != CMSG_LEN(sizeof(int))) return -1;
    int fd;
    memcpy(&fd, CMSG_DATA(h), sizeof(fd));
    return fd;
}

int checkGeometry(int fd, uint64_t size, uint32_t block) {
    uint64_t count;
    uint32_t bytes;
    if (ioctl(fd, DKIOCGETBLOCKSIZE, &bytes) || ioctl(fd, DKIOCGETBLOCKCOUNT, &count))
        return errno;
    return (block && bytes == block && size % block == 0 && size / block == count) ? 0 : EINVAL;
}
