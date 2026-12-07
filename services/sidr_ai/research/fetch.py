"""SSRF-safe, byte-capped HTTP fetching with local_only & loopback SearXNG policy."""

from __future__ import annotations

import ipaddress
import socket
from collections.abc import Callable, Iterable
from dataclasses import dataclass, field
from datetime import UTC, datetime
from urllib.parse import urljoin, urlparse

import httpx

DEFAULT_MAX_FETCH_BYTES = 1_048_576  # 1 MiB
DEFAULT_FETCH_TIMEOUT_S = 10.0
MAX_REDIRECTS = 5
DEFAULT_USER_AGENT = "SidrResearchBot/1.0 (+local-first)"

_ALLOWED_SCHEMES = frozenset({"http", "https"})
_METADATA_HOSTNAMES = frozenset(
    {
        "metadata",
        "metadata.google.internal",
        "metadata.goog",
        "169.254.169.254",
    }
)


class FetchPolicyError(PermissionError):
    """Raised when a URL request violates `local_only`, scheme, or SSRF rules."""


class SSRFBlockedError(FetchPolicyError):
    """Raised when a URL resolves to private, loopback, link-local, or metadata IPs."""


DnsResolver = Callable[[str, int], list[str]]


@dataclass(slots=True)
class FetchResult:
    """Bounded HTTP response payload returned by `safe_fetch_url`."""

    url: str
    final_url: str
    status_code: int
    content_type: str
    body_bytes: bytes
    text: str
    truncated: bool
    fetched_at: float
    fetched_iso: str
    headers: dict[str, str] = field(default_factory=dict)

    def to_metadata_dict(self) -> dict[str, object]:
        return {
            "url": self.url,
            "final_url": self.final_url,
            "status_code": self.status_code,
            "content_type": self.content_type,
            "bytes": len(self.body_bytes),
            "truncated": self.truncated,
            "fetched_at": self.fetched_at,
            "fetched_iso": self.fetched_iso,
        }


def _strip_brackets(host: str) -> str:
    return host.strip().lower().strip("[]")


def is_loopback_host(host: str) -> bool:
    """Return True if `host` is a literal loopback hostname or loopback IP address."""
    cleaned = _strip_brackets(host)
    if not cleaned:
        return False
    if cleaned in ("localhost", "localhost.localdomain"):
        return True
    try:
        ip_obj = ipaddress.ip_address(cleaned)
        return ip_obj.is_loopback
    except ValueError:
        return False


def _origin_key(url: str) -> tuple[str, str, int] | None:
    parsed = urlparse((url or "").strip())
    scheme = parsed.scheme.lower()
    if scheme not in _ALLOWED_SCHEMES:
        return None
    host = _strip_brackets(parsed.hostname or "")
    if not host:
        return None
    try:
        port = parsed.port
    except ValueError:
        return None
    if port is None:
        port = 443 if scheme == "https" else 80
    return (scheme, host, port)


def is_loopback_endpoint_url(url: str) -> bool:
    """Return True if `url` points to a loopback HTTP(S) host."""
    key = _origin_key(url)
    if key is None:
        return False
    return is_loopback_host(key[1])


def is_allowed_loopback_target(url: str, allowed_loopback_urls: Iterable[str]) -> bool:
    """Return True if `url` shares scheme+host+port with an explicitly configured loopback URL."""
    target_key = _origin_key(url)
    if target_key is None or not is_loopback_host(target_key[1]):
        return False
    for entry in allowed_loopback_urls:
        allowed_key = _origin_key(entry)
        if (
            allowed_key is not None
            and is_loopback_host(allowed_key[1])
            and target_key == allowed_key
        ):
            return True
    return False


def default_dns_resolver(host: str, port: int) -> list[str]:
    """Resolve `host` to unique IP strings via `socket.getaddrinfo`."""
    cleaned = _strip_brackets(host)
    try:
        ip_obj = ipaddress.ip_address(cleaned)
        return [str(ip_obj)]
    except ValueError:
        pass
    infos = socket.getaddrinfo(cleaned, port, type=socket.SOCK_STREAM)
    ips: list[str] = []
    for info in infos:
        sockaddr = info[4]
        if sockaddr:
            ip_str = str(sockaddr[0]).split("%", 1)[0]
            if ip_str not in ips:
                ips.append(ip_str)
    return ips


def _classify_disallowed_ip(raw_ip: str) -> str | None:
    try:
        addr = ipaddress.ip_address(raw_ip.split("%", 1)[0])
    except ValueError:
        return f"invalid resolved IP '{raw_ip}'"

    if isinstance(addr, ipaddress.IPv6Address) and addr.ipv4_mapped is not None:
        mapped_reason = _classify_disallowed_ip(str(addr.ipv4_mapped))
        if mapped_reason:
            return mapped_reason

    if addr.is_link_local:
        return f"link-local/metadata IP {addr}"
    if addr.is_loopback:
        return f"loopback IP {addr}"
    if addr.is_private:
        return f"private IP {addr}"
    if addr.is_unspecified:
        return f"unspecified IP {addr}"
    if addr.is_reserved or addr.is_multicast:
        return f"reserved/multicast IP {addr}"
    if not addr.is_global:
        return f"non-public IP {addr}"
    return None


def validate_url_target(
    url: str,
    *,
    local_only: bool = True,
    allowed_loopback_urls: Iterable[str] = (),
    resolver: DnsResolver | None = None,
) -> tuple[str, list[str]]:
    """Validate URL scheme, `local_only`, and SSRF IP restrictions.

    Explicitly configured loopback endpoints (such as a local SearXNG instance)
    remain allowed even under `local_only=True`, provided every resolved address
    is strictly a loopback address.
    """
    cleaned = (url or "").strip()
    if not cleaned:
        raise FetchPolicyError("URL cannot be empty.")

    parsed = urlparse(cleaned)
    scheme = parsed.scheme.lower()
    if scheme not in _ALLOWED_SCHEMES:
        raise FetchPolicyError(
            f"Unsupported URL scheme {scheme!r}; only http and https are allowed."
        )

    host = _strip_brackets(parsed.hostname or "")
    if not host:
        raise FetchPolicyError("URL must contain a valid hostname.")

    try:
        port = parsed.port or (443 if scheme == "https" else 80)
    except ValueError as exc:
        raise FetchPolicyError(f"Invalid URL port: {exc}") from exc

    resolve_fn = resolver or default_dns_resolver
    allowed_loopback = is_allowed_loopback_target(cleaned, allowed_loopback_urls)

    if host in _METADATA_HOSTNAMES and not allowed_loopback:
        raise SSRFBlockedError(f"Blocked SSRF target: cloud metadata host '{host}'.")

    if local_only and not allowed_loopback:
        raise FetchPolicyError(
            "Blocked external web request while safety.local_only=True. "
            "Disable local_only or use a configured loopback SearXNG endpoint."
        )

    try:
        resolved_ips = resolve_fn(host, port)
    except OSError as exc:
        raise FetchPolicyError(f"DNS resolution failed for {host!r}: {exc}") from exc

    if not resolved_ips:
        raise FetchPolicyError(f"DNS resolution returned no IP addresses for {host!r}.")

    if allowed_loopback:
        for ip_str in resolved_ips:
            try:
                addr = ipaddress.ip_address(ip_str.split("%", 1)[0])
            except ValueError as exc:
                raise SSRFBlockedError(
                    f"Configured loopback endpoint {host!r} resolved to invalid IP {ip_str!r}."
                ) from exc
            if not addr.is_loopback:
                raise SSRFBlockedError(
                    f"Configured loopback endpoint {host!r} resolved to non-loopback IP {addr}."
                )
        return (cleaned, resolved_ips)

    if is_loopback_host(host):
        raise SSRFBlockedError(f"Blocked SSRF target: loopback host '{host}'.")

    for ip_str in resolved_ips:
        bad_reason = _classify_disallowed_ip(ip_str)
        if bad_reason is not None:
            raise SSRFBlockedError(f"Blocked SSRF target ({host} -> {bad_reason}).")

    return (cleaned, resolved_ips)


def safe_fetch_url(
    url: str,
    *,
    local_only: bool = True,
    allowed_loopback_urls: Iterable[str] = (),
    max_bytes: int = DEFAULT_MAX_FETCH_BYTES,
    timeout_s: float = DEFAULT_FETCH_TIMEOUT_S,
    headers: dict[str, str] | None = None,
    params: dict[str, str] | None = None,
    transport: httpx.BaseTransport | None = None,
    resolver: DnsResolver | None = None,
    check_emergency_stop: Callable[[], None] | None = None,
    clock: Callable[[], float] | None = None,
) -> FetchResult:
    """Fetch a URL safely with SSRF checks on every hop, strict timeout, and byte cap."""
    if check_emergency_stop is not None:
        check_emergency_stop()

    byte_cap = max(1024, int(max_bytes))
    timeout = max(0.5, float(timeout_s))
    allowed_list = tuple(allowed_loopback_urls)
    current_url = url
    req_params = params

    req_headers = {
        "User-Agent": DEFAULT_USER_AGENT,
        "Accept": "text/html,application/xhtml+xml,application/json,text/plain;q=0.9,*/*;q=0.1",
    }
    if headers:
        req_headers.update(headers)

    with httpx.Client(
        timeout=httpx.Timeout(timeout),
        follow_redirects=False,
        transport=transport,
        trust_env=False,
    ) as client:
        for _hop in range(MAX_REDIRECTS + 1):
            if check_emergency_stop is not None:
                check_emergency_stop()
            validated_url, _ips = validate_url_target(
                current_url,
                local_only=local_only,
                allowed_loopback_urls=allowed_list,
                resolver=resolver,
            )
            with client.stream(
                "GET",
                validated_url,
                headers=req_headers,
                params=req_params,
            ) as resp:
                req_params = None  # Query params already baked into first hop URL
                if resp.is_redirect:
                    location = resp.headers.get("location", "").strip()
                    if not location:
                        raise FetchPolicyError(
                            f"Redirect {resp.status_code} missing Location header."
                        )
                    current_url = urljoin(str(resp.url), location)
                    continue

                resp.raise_for_status()
                chunks: list[bytes] = []
                total = 0
                truncated = False
                for chunk in resp.iter_bytes():
                    if check_emergency_stop is not None:
                        check_emergency_stop()
                    if not chunk:
                        continue
                    remaining = byte_cap - total
                    if remaining <= 0:
                        truncated = True
                        break
                    if len(chunk) > remaining:
                        chunks.append(chunk[:remaining])
                        total += remaining
                        truncated = True
                        break
                    chunks.append(chunk)
                    total += len(chunk)

                raw_bytes = b"".join(chunks)
                charset = resp.encoding or "utf-8"
                decoded = raw_bytes.decode(charset, errors="replace")
                ts = (clock() if clock is not None else datetime.now(UTC).timestamp())
                iso = datetime.fromtimestamp(ts, tz=UTC).isoformat()
                lowered_headers = {k.lower(): v for k, v in resp.headers.items()}
                content_type = lowered_headers.get("content-type", "")
                return FetchResult(
                    url=url,
                    final_url=str(resp.url),
                    status_code=resp.status_code,
                    content_type=content_type,
                    body_bytes=raw_bytes,
                    text=decoded,
                    truncated=truncated,
                    fetched_at=ts,
                    fetched_iso=iso,
                    headers=lowered_headers,
                )

    raise FetchPolicyError(f"Exceeded maximum redirects ({MAX_REDIRECTS}) fetching {url}.")
