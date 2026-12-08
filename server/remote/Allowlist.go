package remote

import (
	"net"
	"strings"
)

// NormalizeIP converts an IP string (with optional port, brackets, zone, or ::ffff: prefix)
// into a canonical IPv4 or IPv6 string. Returns "" if unparseable.
func NormalizeIP(raw string) string {
	s := strings.TrimSpace(raw)
	if s == "" {
		return ""
	}
	if host, _, err := net.SplitHostPort(s); err == nil {
		s = host
	}
	s = strings.TrimPrefix(s, "[")
	s = strings.TrimSuffix(s, "]")
	if idx := strings.IndexByte(s, '%'); idx != -1 {
		s = s[:idx]
	}
	ip := net.ParseIP(s)
	if ip == nil {
		return ""
	}
	if v4 := ip.To4(); v4 != nil {
		return v4.String()
	}
	return ip.String()
}

// ExtractClientIP extracts and normalizes the IP address from an HTTP RemoteAddr string.
func ExtractClientIP(remoteAddr string) string {
	if norm := NormalizeIP(remoteAddr); norm != "" {
		return norm
	}
	return strings.TrimSpace(remoteAddr)
}

// IsIPAllowed checks whether ipStr matches any entry in allowlist.
// Supports "*", exact IPv4/IPv6 (including IPv4-mapped IPv6 normalization),
// prefix wildcards like "172.20.*", and CIDR ranges like "172.20.0.0/16".
func IsIPAllowed(ipStr string, allowlist []string) bool {
	if len(allowlist) == 0 {
		return false
	}
	normClient := NormalizeIP(ipStr)
	parsedClient := net.ParseIP(normClient)

	for _, rawPattern := range allowlist {
		pat := strings.TrimSpace(rawPattern)
		if pat == "" {
			continue
		}
		if pat == "*" {
			return true
		}
		if strings.Contains(pat, "/") {
			if _, ipNet, err := net.ParseCIDR(pat); err == nil && parsedClient != nil {
				if ipNet.Contains(parsedClient) {
					return true
				}
			}
			continue
		}
		if strings.HasSuffix(pat, "*") {
			prefix := strings.TrimSuffix(pat, "*")
			if normClient != "" && strings.HasPrefix(normClient, prefix) {
				return true
			}
			if strings.HasPrefix(strings.TrimSpace(ipStr), prefix) {
				return true
			}
			continue
		}
		normPat := NormalizeIP(pat)
		if normClient != "" && normPat != "" {
			if normClient == normPat {
				return true
			}
			parsedPat := net.ParseIP(normPat)
			if parsedPat != nil && parsedClient != nil && parsedPat.Equal(parsedClient) {
				return true
			}
		}
	}
	return false
}
