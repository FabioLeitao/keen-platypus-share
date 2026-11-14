// Package verify checks operator-issued Ed25519 JWTs (public key only).
//
// Downstream modules (e.g. keen-platypus) import this package to reuse the
// same verify.Token semantics as License Studio without access to signing keys
// or internal issuance logic.
package verify

// Grant is a per-product entitlement level.
type Grant string

const (
	GrantLicensed Grant = "licensed"
	GrantOpenCore Grant = "open-core"
	GrantTrial    Grant = "trial"
)

// Tier is the contractual tier.
type Tier string

const (
	TierCommunity  Tier = "community"
	TierPro        Tier = "pro"
	TierEnterprise Tier = "enterprise"
)

// Claims is the signed license payload (JWT body). Field names follow the
// data-boar / license-studio db* convention; standard JWT claims use iss/sub/
// iat/nbf/exp.
type Claims struct {
	Issuer    string `json:"iss"`
	Subject   string `json:"sub"`
	IssuedAt  int64  `json:"iat"`
	NotBefore int64  `json:"nbf"`
	ExpiresAt int64  `json:"exp"`

	Grants map[string]Grant `json:"grants"`

	MachineFingerprint string `json:"dbmfp"`

	MaxRows    int   `json:"dbmaxrows,omitempty"`
	Tier       Tier  `json:"dbtier,omitempty"`
	GraceUntil int64 `json:"dbgrace,omitempty"`
	Trial      bool  `json:"dbtrial,omitempty"`

	ContractID   string `json:"dbcid,omitempty"`
	ContractName string `json:"dbcname,omitempty"`
	KeyID        string `json:"dbkid,omitempty"`
}

// Allows reports whether a bestial is fully licensed under these claims.
func (c Claims) Allows(bestial string) bool { return c.Grants[bestial] == GrantLicensed }
