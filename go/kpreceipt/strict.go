package kpreceipt

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"strings"
)

const maxStrictJSONDepth = 64

// CheckStrictJSON rejects duplicate object keys at any depth and non-whitespace after the first value.
func CheckStrictJSON(data []byte) error {
	return checkStrictJSON(data)
}

// checkStrictJSON rejects duplicate object keys at any depth and non-whitespace after the first value.
func checkStrictJSON(data []byte) error {
	dec := json.NewDecoder(bytes.NewReader(data))
	depth, err := strictWalk(dec)
	if err != nil {
		return err
	}
	if depth != 0 {
		return fmt.Errorf("strict JSON: unexpected end of input")
	}
	off := dec.InputOffset()
	if off < 0 || int(off) > len(data) {
		off = 0
	}
	for _, b := range data[off:] {
		if !isJSONWhitespace(b) {
			return fmt.Errorf("trailing data after JSON value")
		}
	}
	return nil
}

type strictFrame struct {
	isArray    bool
	wantKey    bool
	keys       map[string]bool
	path       string
	elemIndex  int
	pendingKey string
}

func strictWalk(dec *json.Decoder) (depth int, err error) {
	tok, err := dec.Token()
	if err != nil {
		return 0, fmt.Errorf("strict JSON: %w", err)
	}
	d, ok := tok.(json.Delim)
	if !ok || d != '{' {
		return 0, fmt.Errorf("strict JSON: root value must be a JSON object")
	}

	var stack []*strictFrame
	stack = append(stack, &strictFrame{
		wantKey: true,
		keys:    make(map[string]bool),
		path:    "$",
	})
	depth = 1

	for {
		tok, err := dec.Token()
		if err == io.EOF {
			if len(stack) != 0 {
				return depth, fmt.Errorf("strict JSON: unexpected end of input")
			}
			return 0, nil
		}
		if err != nil {
			return depth, fmt.Errorf("strict JSON: %w", err)
		}

		top := stack[len(stack)-1]

		switch v := tok.(type) {
		case json.Delim:
			switch v {
			case '{':
				if depth >= maxStrictJSONDepth {
					return depth, fmt.Errorf("strict JSON: depth exceeds %d", maxStrictJSONDepth)
				}
				if top.isArray {
					childPath := fmt.Sprintf("%s[%d]", top.path, top.elemIndex)
					stack = append(stack, &strictFrame{
						wantKey: true,
						keys:    make(map[string]bool),
						path:    childPath,
					})
					depth++
					continue
				}
				childPath, err := strictChildPath(top)
				if err != nil {
					return depth, err
				}
				stack = append(stack, &strictFrame{
					wantKey: true,
					keys:    make(map[string]bool),
					path:    childPath,
				})
				if !top.isArray {
					top.pendingKey = ""
				}
				depth++
			case '}':
				if top.isArray {
					return depth, fmt.Errorf("strict JSON: unexpected } at %s", top.path)
				}
				stack = stack[:len(stack)-1]
				depth--
				stack, err = strictAfterValue(stack)
				if err != nil {
					return depth, err
				}
				if len(stack) == 0 {
					return 0, nil
				}
			case '[':
				if depth >= maxStrictJSONDepth {
					return depth, fmt.Errorf("strict JSON: depth exceeds %d", maxStrictJSONDepth)
				}
				if top.isArray {
					childPath := fmt.Sprintf("%s[%d]", top.path, top.elemIndex)
					stack = append(stack, &strictFrame{
						isArray: true,
						path:    childPath,
					})
					depth++
					continue
				}
				childPath, err := strictChildPath(top)
				if err != nil {
					return depth, err
				}
				stack = append(stack, &strictFrame{
					isArray: true,
					path:    childPath,
				})
				if !top.isArray {
					top.pendingKey = ""
				}
				depth++
			case ']':
				if !top.isArray {
					return depth, fmt.Errorf("strict JSON: unexpected ] at %s", top.path)
				}
				stack = stack[:len(stack)-1]
				depth--
				stack, err = strictAfterValue(stack)
				if err != nil {
					return depth, err
				}
			default:
				return depth, fmt.Errorf("strict JSON: invalid delimiter %q", v)
			}
		case string:
			if top.isArray {
				stack, err = strictAfterValue(stack)
				if err != nil {
					return depth, err
				}
				continue
			}
			if top.wantKey {
				for existing := range top.keys {
					if strings.EqualFold(existing, v) && existing != v {
						return depth, fmt.Errorf("strict JSON: case-variant duplicate keys %q and %q at %s", existing, v, top.path)
					}
				}
				if top.keys[v] {
					return depth, fmt.Errorf("strict JSON: duplicate key %q at %s", v, top.path)
				}
				top.keys[v] = true
				top.pendingKey = v
				top.wantKey = false
				continue
			}
			stack, err = strictAfterValue(stack)
			if err != nil {
				return depth, err
			}
		default:
			if top.isArray {
				stack, err = strictAfterValue(stack)
				if err != nil {
					return depth, err
				}
				continue
			} else if top.wantKey {
				return depth, fmt.Errorf("strict JSON: unexpected value at %s", top.path)
			}
			stack, err = strictAfterValue(stack)
			if err != nil {
				return depth, err
			}
		}
	}
}

func strictChildPath(top *strictFrame) (string, error) {
	if top.isArray {
		return fmt.Sprintf("%s[%d]", top.path, top.elemIndex), nil
	}
	if top.wantKey {
		return "", fmt.Errorf("strict JSON: unexpected composite at %s", top.path)
	}
	return strictJoinPath(top.path, top.pendingKey), nil
}

func strictJoinPath(base, key string) string {
	if base == "$" {
		return "$." + key
	}
	return base + "." + key
}

func isJSONWhitespace(b byte) bool {
	switch b {
	case ' ', '\t', '\n', '\r':
		return true
	default:
		return false
	}
}

func strictAfterValue(stack []*strictFrame) ([]*strictFrame, error) {
	if len(stack) == 0 {
		return stack, nil
	}
	top := stack[len(stack)-1]
	if top.isArray {
		top.elemIndex++
		return stack, nil
	}
	top.wantKey = true
	top.pendingKey = ""
	return stack, nil
}
