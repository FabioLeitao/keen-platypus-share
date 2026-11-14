package main

import (
	"crypto/ed25519"
	"crypto/mldsa"
	"encoding/base64"
	"encoding/binary"
	"encoding/pem"
	"fmt"
	"os"
	"strings"
)

// LoadEd25519SSHPublicKey reads an Ed25519 public key in OpenSSH authorized-key
// format ("ssh-ed25519 <base64> [comment]"), the format the org's golden keys
// are distributed in (~/.keys/data-boar/*.pub). Hand-parsed (not
// golang.org/x/crypto/ssh) -- the wire format is small, stable, and a single
// key type, so a real dependency for it would be disproportionate.
func LoadEd25519SSHPublicKey(path string) (ed25519.PublicKey, error) {
	raw, err := os.ReadFile(path) //#nosec G304 -- key/license file path is operator/CLI-supplied; read-only parse
	if err != nil {
		return nil, fmt.Errorf("ed25519: read %s: %w", path, err)
	}
	pub, err := ParseEd25519SSHPublicKey(raw)
	if err != nil {
		return nil, fmt.Errorf("ed25519: %s: %w", path, err)
	}
	return pub, nil
}

// ParseEd25519SSHPublicKey parses an OpenSSH ssh-ed25519 authorized-key blob.
func ParseEd25519SSHPublicKey(raw []byte) (ed25519.PublicKey, error) {
	fields := strings.Fields(string(raw))
	if len(fields) < 2 || fields[0] != "ssh-ed25519" {
		got := ""
		if len(fields) > 0 {
			got = fields[0]
		}
		return nil, fmt.Errorf("expected \"ssh-ed25519 <base64>...\", got %q", got)
	}
	blob, err := base64.StdEncoding.DecodeString(fields[1])
	if err != nil {
		return nil, fmt.Errorf("bad base64: %w", err)
	}

	// SSH wire format: string("ssh-ed25519") + string(32-byte pubkey).
	// Each "string" is a 4-byte big-endian length prefix followed by the bytes.
	readString := func(b []byte) (string []byte, rest []byte, err error) {
		if len(b) < 4 {
			return nil, nil, fmt.Errorf("truncated length prefix")
		}
		n := binary.BigEndian.Uint32(b[:4])
		b = b[4:]
		if uint64(len(b)) < uint64(n) {
			return nil, nil, fmt.Errorf("truncated field (want %d, have %d)", n, len(b))
		}
		return b[:n], b[n:], nil
	}
	algo, rest, err := readString(blob)
	if err != nil {
		return nil, err
	}
	if string(algo) != "ssh-ed25519" {
		return nil, fmt.Errorf("wire algo %q != ssh-ed25519", algo)
	}
	keyBytes, _, err := readString(rest)
	if err != nil {
		return nil, err
	}
	if len(keyBytes) != ed25519.PublicKeySize {
		return nil, fmt.Errorf("key is %d bytes, want %d", len(keyBytes), ed25519.PublicKeySize)
	}
	return ed25519.PublicKey(keyBytes), nil
}

// LoadMLDSAPublicKeyPEM reads an ML-DSA-65 public key from the same PEM format
// license-studio writes (internal/sign.WriteMLDSAPublicKeyPEM) -- reimplemented
// here, not imported: internal/ packages are not importable across modules.
func LoadMLDSAPublicKeyPEM(path string) (*mldsa.PublicKey, error) {
	raw, err := os.ReadFile(path) //#nosec G304 -- key/license file path is operator/CLI-supplied; read-only parse
	if err != nil {
		return nil, fmt.Errorf("mldsa: read %s: %w", path, err)
	}
	pub, err := ParseMLDSAPublicKeyPEM(raw)
	if err != nil {
		return nil, fmt.Errorf("mldsa: %s: %w", path, err)
	}
	return pub, nil
}

// ParseMLDSAPublicKeyPEM parses the ML-DSA-65 PUBLIC KEY PEM license-studio writes.
func ParseMLDSAPublicKeyPEM(raw []byte) (*mldsa.PublicKey, error) {
	const pemType = "ML-DSA-65 PUBLIC KEY"
	blk, _ := pem.Decode(raw)
	if blk == nil {
		return nil, fmt.Errorf("not PEM")
	}
	if blk.Type != pemType {
		return nil, fmt.Errorf("expected PEM type %q, got %q", pemType, blk.Type)
	}
	return mldsa.NewPublicKey(mldsa.MLDSA65(), blk.Bytes)
}
