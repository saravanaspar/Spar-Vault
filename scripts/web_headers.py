"""Security headers for the hosted and the local web vault."""

CSP = (
    "default-src 'none'; base-uri 'self'; script-src 'self' 'wasm-unsafe-eval'; "
    "style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self'; "
    "connect-src 'self'; worker-src 'self' blob:; manifest-src 'self'; "
    "object-src 'none'; form-action 'none'; frame-ancestors 'none'"
)
HEADERS = {
    "Content-Security-Policy": CSP,
    "X-Content-Type-Options": "nosniff",
    "Referrer-Policy": "no-referrer",
    "Cross-Origin-Opener-Policy": "same-origin",
    "Cross-Origin-Embedder-Policy": "require-corp",
    "Cross-Origin-Resource-Policy": "same-origin",
    "Permissions-Policy": "camera=(), microphone=(), geolocation=(), payment=(), usb=()",
    # no-transform stops proxies from adding scripts of their own to the page.
    "Cache-Control": "no-cache, no-transform",
}
# Public HTTPS hosting only; browsers ignore this header on plain localhost.
HOSTED_ONLY = {"Strict-Transport-Security": "max-age=31536000"}


def nginx_headers():
    """The same headers for hosting/nginx.conf."""
    return "".join(f'add_header {name} "{value}" always;\n' for name, value in {**HEADERS, **HOSTED_ONLY}.items())


def headers_file():
    """The _headers format read by Cloudflare Pages and Netlify."""
    lines = [f"  {name}: {value}" for name, value in {**HEADERS, **HOSTED_ONLY}.items()]
    return "/*\n" + "\n".join(lines) + "\n"


if __name__ == "__main__":
    print(nginx_headers(), end="")
