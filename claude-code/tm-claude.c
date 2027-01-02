/* The Claude Code pack's application: runs the unmodified binary on the prompt on
 * standard input, against a loopback-only HTTP endpoint, and carries its one
 * Messages request to the host over the mailbox effect pipe. It holds no
 * credential and has no network device: the host owns the key and origin. */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

/* From tinymachines: build with -I tools/boot-bundle. */
#include "mailbox-app.h"

#ifndef CLAUDE_ROOT
#define CLAUDE_ROOT "/software/claude-code"
#endif
#ifdef __x86_64__
#define CLAUDE_LOADER CLAUDE_ROOT "/lib/ld-linux-x86-64.so.2"
#else
#define CLAUDE_LOADER CLAUDE_ROOT "/lib/ld-linux-aarch64.so.1"
#endif
#define CLAUDE_LIBRARIES CLAUDE_ROOT "/lib"
#define CLAUDE_BINARY CLAUDE_ROOT "/package/claude"

enum { max_request = max_app_body, effect_in = app_peer_response_fd, effect_out = app_peer_request_fd };
enum { max_prompt = 16384 };

static unsigned char request[max_request];
static unsigned char piece[4096];

static int read_full(int fd, unsigned char *dst, size_t count)
{
    while (count) {
        ssize_t n = read(fd, dst, count);
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0)
            return -1;
        dst += n;
        count -= (size_t)n;
    }
    return 0;
}

static int write_full(int fd, const unsigned char *src, size_t count)
{
    while (count) {
        ssize_t n = write(fd, src, count);
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0)
            return -1;
        src += n;
        count -= (size_t)n;
    }
    return 0;
}

/* Read one HTTP request: headers, then exactly Content-Length body bytes.
 * The buffer is zeroed here, so it is NUL-terminated and holds nothing of an earlier request. */
static ssize_t read_http(int fd)
{
    size_t have = 0, head = 0;
    long length = 0;
    memset(request, 0, sizeof(request));
    while (have < sizeof(request) - 1) {
        if (!head) {
            const char *end = strstr((const char *)request, "\r\n\r\n");
            if (end) {
                head = (size_t)(end - (const char *)request) + 4;
                const char *field = strcasestr((const char *)request, "\r\ncontent-length:");
                if (!field || (size_t)(field - (const char *)request) >= head)
                    return -1;
                length = strtol(field + 17, NULL, 10);
                if (length < 0 || (size_t)length > sizeof(request) - 1 - head)
                    return -1;
            }
        }
        if (head && have >= head + (size_t)length)
            return (ssize_t)(head + (size_t)length);
        ssize_t n = read(fd, request + have, sizeof(request) - 1 - have);
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0)
            return -1;
        have += (size_t)n;
    }
    return -1;
}

/* Carry the request to the host and stream its response to the client. */
static int serve_model(int client, size_t length)
{
    unsigned char header[5] = { app_model_request };
    store_be32(header + 1, (uint32_t)length);
    if (write_full(effect_out, header, sizeof(header)) != 0 ||
        write_full(effect_out, request, length) != 0)
        return -1;
    static const char head[] =
        "HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\nconnection: close\r\n\r\n";
    int started = 0;
    for (;;) {
        unsigned char meta[5];
        if (read_full(effect_in, meta, sizeof(meta)) != 0)
            return -1;
        size_t count = load_be32(meta + 1);
        if (count > sizeof(piece) || read_full(effect_in, piece, count) != 0)
            return -1;
        if (meta[0] == app_model_end) {
            if (count != 1 || piece[0] != 0) {
                static const char bad[] =
                    "HTTP/1.1 502 Bad Gateway\r\nconnection: close\r\ncontent-length: 0\r\n\r\n";
                if (!started)
                    write_full(client, (const unsigned char *)bad, sizeof(bad) - 1);
                return -1;
            }
            return 0;
        }
        if (meta[0] != app_model_data)
            return -1;
        if (!started && write_full(client, (const unsigned char *)head, sizeof(head) - 1) != 0)
            return -1;
        started = 1;
        if (write_full(client, piece, count) != 0)
            return -1;
    }
}

static int fail(int status, const char *line)
{
    fprintf(stderr, "tm-claude: %s\n", line);
    return status;
}

static int turn_failed(void)
{
    return fail(4, "the model turn failed: the host refused the request or the upstream failed; "
                   "check --model-credential");
}

/* Well-formed UTF-8 without NUL, which would cut the argument short. */
static int is_text(const unsigned char *s, size_t length)
{
    for (size_t i = 0; i < length;) {
        unsigned char c = s[i++], low = 0x80, high = 0xbf;
        if (c && c < 0x80)
            continue;
        size_t more = c >= 0xc2 && c <= 0xdf ? 1 : c >= 0xe0 && c <= 0xef ? 2
                    : c >= 0xf0 && c <= 0xf4 ? 3 : 0;
        if (!more || more > length - i)
            return 0;
        /* The second byte's range excludes overlong forms, surrogates and > U+10FFFF. */
        if (c == 0xe0) low = 0xa0;
        if (c == 0xed) high = 0x9f;
        if (c == 0xf0) low = 0x90;
        if (c == 0xf4) high = 0x8f;
        for (; more; more--, i++, low = 0x80, high = 0xbf)
            if (s[i] < low || s[i] > high)
                return 0;
    }
    return 1;
}

int main(int argc, char **argv)
{
    if (argc == 2 && strcmp(argv[1], "--version") == 0) {
        execl(CLAUDE_LOADER, CLAUDE_LOADER, "--library-path", CLAUDE_LIBRARIES, CLAUDE_BINARY,
              "--version", (char *)NULL);
        return turn_failed();
    }

    /* One byte over the limit, to tell it from the limit, and one for the NUL. */
    static unsigned char prompt[max_prompt + 2];
    size_t length = 0;
    ssize_t n;
    while ((n = read(STDIN_FILENO, prompt + length, sizeof(prompt) - 1 - length)) > 0)
        length += (size_t)n;
    int usable = n == 0 && length <= max_prompt && is_text(prompt, length);
    /* The host compares with trailing ASCII whitespace trimmed. */
    while (length && memchr(" \t\n\f\r", prompt[length - 1], 5))
        length--;
    if (!usable || length == 0)
        return fail(5, "give a prompt on standard input, as UTF-8 of at most 16384 bytes");
    prompt[length] = 0;
    /* A client that goes away is a failed write, not a silent death. */
    signal(SIGPIPE, SIG_IGN);

    int listener = socket(AF_INET, SOCK_STREAM | SOCK_CLOEXEC, 0);
    struct sockaddr_in address = { .sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
    socklen_t size = sizeof(address);
    if (listener < 0 || bind(listener, (struct sockaddr *)&address, sizeof(address)) != 0 ||
        listen(listener, 1) != 0 || getsockname(listener, (struct sockaddr *)&address, &size) != 0)
        return turn_failed();
    char url[64];
    snprintf(url, sizeof(url), "ANTHROPIC_BASE_URL=http://127.0.0.1:%u", ntohs(address.sin_port));

    int output[2];
    if (pipe2(output, O_CLOEXEC) != 0)
        return turn_failed();
    pid_t child = fork();
    if (child < 0)
        return turn_failed();
    if (child == 0) {
        /* Its stderr could quote the prompt, and failure is one line of ours. */
        int null = open("/dev/null", O_WRONLY | O_CLOEXEC);
        if (null < 0 || dup2(null, STDERR_FILENO) < 0 || dup2(output[1], STDOUT_FILENO) < 0)
            _exit(125);
        signal(SIGPIPE, SIG_DFL);
        char *const args[] = {
            CLAUDE_LOADER, "--library-path", CLAUDE_LIBRARIES, CLAUDE_BINARY, "--bare", "--print", "--tools", "", "--strict-mcp-config",
            "--disable-slash-commands", "--no-session-persistence", "--model",
            "claude-sonnet-4-6", "--", (char *)prompt, NULL,
        };
        char *const env[] = {
            "HOME=/tmp", "PATH=/usr/bin:/bin", url,
            "ANTHROPIC_API_KEY=tm-development-placeholder-not-a-credential",
            "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1", "CLAUDE_CODE_MAX_OUTPUT_TOKENS=4096",
            /* A retry is a second request, which only delays the failure. */
            "CLAUDE_CODE_MAX_RETRIES=0",
            "CLAUDE_CODE_DISABLE_ADAPTIVE_THINKING=1", "MAX_THINKING_TOKENS=0", NULL,
        };
        if (chdir("/tmp") != 0)
            _exit(124);
        execve(args[0], args, env);
        _exit(126);
    }
    close(output[1]);

    /* The first request is the turn. Any other is refused: one turn per invocation. */
    static unsigned char text[max_app_body];
    size_t text_len = 0;
    int served = 0, turn_ok = 1, asked_again = 0;
    struct pollfd fds[2] = { { listener, POLLIN, 0 }, { output[0], POLLIN, 0 } };
    while (fds[1].fd >= 0) {
        if (poll(fds, 2, -1) < 0 && errno != EINTR)
            return turn_failed();
        if (fds[0].revents & POLLIN) {
            int client = accept4(listener, NULL, NULL, SOCK_CLOEXEC);
            if (client >= 0) {
                ssize_t got = served ? -1 : read_http(client);
                if (got > 0) {
                    served = 1;
                    turn_ok = serve_model(client, (size_t)got) == 0;
                } else {
                    asked_again |= served;
                    static const char busy[] =
                        "HTTP/1.1 503 Service Unavailable\r\nconnection: close\r\ncontent-length: 0\r\n\r\n";
                    write_full(client, (const unsigned char *)busy, sizeof(busy) - 1);
                }
                close(client);
            }
        }
        if (fds[1].revents & (POLLIN | POLLHUP)) {
            n = read(output[0], text + text_len, sizeof(text) - text_len);
            if (n < 0 && errno == EINTR)
                continue;
            if (n <= 0) /* Or the buffer is full, which fails below. */
                fds[1].fd = -1;
            else
                text_len += (size_t)n;
        }
    }
    close(output[0]);
    int status;
    int clean = waitpid(child, &status, 0) == child && WIFEXITED(status) && WEXITSTATUS(status) == 0;
    if (clean && !served)
        return fail(4, "Claude Code answered without asking the model; "
                       "a prompt starting with / is read as a command");
    if (!clean || !served || !turn_ok || text_len == 0 || text_len == sizeof(text)) {
        /* The turn went through, so what failed is Claude Code asking to continue. */
        if (served && turn_ok && asked_again)
            return fail(4, "the reply passed the 4096-token limit");
        return turn_failed();
    }
    if (write_full(STDOUT_FILENO, text, text_len) != 0)
        return turn_failed();
    return 0;
}
