package network

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"

	"src.solsynth.dev/islandui/iuf/oauth"
)

// APIError is a failed Personality/Solar Network request with the server's
// message, status and machine code when it sent one.
type APIError struct {
	Status  int
	Code    string
	Message string
	Meta    map[string]any
}

func (e *APIError) Error() string {
	if e.Message != "" {
		return e.Message
	}
	if e.Status > 0 {
		return fmt.Sprintf("request failed (HTTP %d)", e.Status)
	}
	return "request failed"
}

// ErrorMessage turns any error into the short user-facing text the screens
// show.
func ErrorMessage(err error) string {
	if err == nil {
		return ""
	}
	if e, ok := err.(*APIError); ok {
		if e.Message != "" {
			return e.Message
		}
		if e.Status > 0 {
			return fmt.Sprintf("Request failed (HTTP %d).", e.Status)
		}
	}
	return err.Error()
}

// ErrorCode returns the machine code of err, if any.
func ErrorCode(err error) string {
	if e, ok := err.(*APIError); ok {
		return e.Code
	}
	return ""
}

// IsAuthCanceled reports whether err is the user dismissing the system
// sign-in sheet rather than a failed sign-in.
func IsAuthCanceled(err error) bool {
	return errors.Is(err, oauth.ErrCanceled)
}

// IsUnauthorized reports whether Solar Network refused the request itself: no
// session, an expired one, or an account without the right to what was asked
// for. AI authorization refusals are a separate gate, not this.
func IsUnauthorized(err error) bool {
	e, ok := err.(*APIError)
	if !ok {
		return false
	}
	if IsAIAuthorizationRequired(err) {
		return false
	}
	return e.Status == 401 || e.Status == 403
}

// AIAuthorizationCode is the server code asking the client to accept the AI
// terms and connect Persona's Solar Network OAuth grant.
const AIAuthorizationCode = "AI_AUTHORIZATION_REQUIRED"

// DefaultAITermsURL is where the AI terms live when the server names none.
const DefaultAITermsURL = "https://solsynth.dev/terms/user-agreement"

// AIAuthorizationMeta returns the metadata of an AI authorization refusal.
func AIAuthorizationMeta(err error) (map[string]any, bool) {
	e, ok := err.(*APIError)
	if !ok || e.Code != AIAuthorizationCode {
		return nil, false
	}
	if e.Meta == nil {
		return map[string]any{}, true
	}
	return e.Meta, true
}

// IsAIAuthorizationRequired reports whether err is the AI terms/OAuth gate.
func IsAIAuthorizationRequired(err error) bool {
	_, ok := AIAuthorizationMeta(err)
	return ok
}

// IsAbort reports whether err means the caller cancelled the request.
func IsAbort(err error) bool {
	return err == nil
}

func apiErrorFrom(status int, body []byte) *APIError {
	e := &APIError{Status: status}
	var m map[string]any
	if json.Unmarshal(body, &m) == nil {
		if msg := str(m["detail"]); msg != "" {
			e.Message = msg
		} else if msg := str(m["message"]); msg != "" {
			e.Message = msg
		} else if msg := str(m["error"]); msg != "" {
			e.Message = msg
		}
		if msg := str(m["error_description"]); e.Message == "" && msg != "" {
			e.Message = msg
		}
		e.Code = str(m["code"])
		if meta, ok := m["meta"].(map[string]any); ok {
			e.Meta = meta
		}
		if e.Message == "" {
			if em, ok := m["error"].(map[string]any); ok {
				e.Message = str(em["message"])
			}
		}
	}
	return e
}

func decodeJSON[T any](data []byte, out *T) error {
	if len(data) == 0 {
		return nil
	}
	return json.Unmarshal(data, out)
}

// --- loose JSON helpers matching the Dart parsers ---

func str(v any) string {
	if v == nil {
		return ""
	}
	switch x := v.(type) {
	case string:
		return strings.TrimSpace(x)
	case float64:
		return strconv.FormatFloat(x, 'f', -1, 64)
	case json.Number:
		return x.String()
	case bool:
		return strconv.FormatBool(x)
	default:
		return strings.TrimSpace(fmt.Sprint(x))
	}
}

func optStr(v any) *string {
	s := str(v)
	if s == "" {
		return nil
	}
	return &s
}

func rawStr(v any) string {
	if v == nil {
		return ""
	}
	if s, ok := v.(string); ok {
		return s
	}
	b, err := json.Marshal(v)
	if err == nil {
		return string(b)
	}
	return fmt.Sprint(v)
}

func intVal(v any) int {
	switch x := v.(type) {
	case float64:
		return int(x)
	case int:
		return x
	case json.Number:
		n, _ := x.Int64()
		return int(n)
	case string:
		n, _ := strconv.Atoi(strings.TrimSpace(x))
		return n
	case bool:
		if x {
			return 1
		}
		return 0
	}
	return 0
}

func floatVal(v any) (float64, bool) {
	switch x := v.(type) {
	case float64:
		return x, true
	case int:
		return float64(x), true
	case json.Number:
		f, err := x.Float64()
		return f, err == nil
	case string:
		f, err := strconv.ParseFloat(strings.TrimSpace(x), 64)
		return f, err == nil
	}
	return 0, false
}

func floatPtr(v any) *float64 {
	if f, ok := floatVal(v); ok {
		return &f
	}
	return nil
}

func intPtr(v any) *int {
	if n, ok := v.(float64); ok {
		i := int(n)
		return &i
	}
	if s, ok := v.(string); ok {
		if n, err := strconv.Atoi(strings.TrimSpace(s)); err == nil {
			return &n
		}
	}
	return nil
}

func positiveIntPtr(v any) *int {
	if n := intVal(v); n > 0 {
		return &n
	}
	return nil
}

func boolVal(v any) bool {
	b, _ := v.(bool)
	return b
}

func boolPtr(v any) *bool {
	if b, ok := v.(bool); ok {
		return &b
	}
	return nil
}

func timePtr(v any) *time.Time {
	s := str(v)
	if s == "" {
		return nil
	}
	t, err := time.Parse(time.RFC3339Nano, s)
	if err != nil {
		t, err = time.Parse("2006-01-02T15:04:05.999999999Z07:00", s)
	}
	if err != nil {
		return nil
	}
	local := t.Local()
	return &local
}

func mapVal(v any) map[string]any {
	if m, ok := v.(map[string]any); ok {
		return m
	}
	return nil
}

func listVal(v any) []any {
	if l, ok := v.([]any); ok {
		return l
	}
	return nil
}

func stringList(v any) []string {
	var out []string
	for _, item := range listVal(v) {
		if s := str(item); s != "" {
			out = append(out, s)
		}
	}
	return out
}

func intField(m map[string]any, key string) int {
	if m == nil {
		return 0
	}
	return intVal(m[key])
}

func stringMap(v any) map[string]string {
	out := map[string]string{}
	if m, ok := v.(map[string]any); ok {
		for k, val := range m {
			if strings.TrimSpace(k) != "" {
				out[strings.TrimSpace(k)] = str(val)
			}
		}
	}
	return out
}

func readResponse(resp *http.Response) ([]byte, error) {
	defer resp.Body.Close()
	return readAll(resp.Body)
}
