package remote

import (
	"encoding/json"
	"fmt"
	"math"
	"strings"
	"time"
)

const (
	ProtocolVersion = "1.0"
	SoftwareID      = "prism"

	KindRequest  = "request"
	KindResponse = "response"
	KindEvent    = "event"

	TypeSet    = "set"
	TypeRead   = "read"
	TypeAction = "action"

	// Canonical Error Codes
	CodeOK                = "OK"
	CodeInvalidPacket     = "INVALID_PACKET"
	CodeInvalidParam      = "INVALID_PARAM"
	CodeUnknownParam      = "UNKNOWN_PARAM"
	CodeUnknownAction     = "UNKNOWN_ACTION"
	CodeInvalidState      = "INVALID_STATE"
	CodeBusy              = "BUSY"
	CodeHardwareNotLocked = "HARDWARE_NOT_LOCKED"
	CodeInProgress        = "IN_PROGRESS"
	CodeNotFound          = "NOT_FOUND"
	CodeInternalError     = "INTERNAL_ERROR"

	// Remote Execution States
	StateIDLE       = "IDLE"
	StateRUNNING    = "RUNNING"
	StatePROCESSING = "PROCESSING"
	StateCOMPLETED  = "COMPLETED"
	StateFAILED     = "FAILED"

	// PRISM Actions
	ActionDescribe       = "describe"
	ActionStartTest      = "start_test"
	ActionStopTest       = "stop_test"
	ActionRFUplink       = "rf_uplink"
	ActionRemoveRFUplink = "remove_rf_uplink"
	ActionRouteTSM       = "route_tsm"
	ActionSetTSMAttn     = "set_tsm_attn"
	ActionSpectrumDump   = "spectrum_dump"
	ActionScreenshot     = "screenshot"
	ActionCheckData      = "check_data"
	ActionResetParams    = "reset_params"

	// PRISM Events
	EventConnected           = "connected"
	EventCapabilitiesChanged = "capabilities_changed"
	EventTestStarted         = "test_started"
	EventTestProgress        = "test_progress"
	EventResultsReady        = "results_ready"
	EventTestFailed          = "test_failed"
)

var ScreenshotProfiles = []string{
	"Screenshot",
	"Magnitude",
	"Pulse Magnitude",
	"Pulse Frequency",
	"Pulse Phase",
	"Spectrogram",
}

// Envelope is the Section 4.5 universal wire envelope shared across CORE and hosts.
type Envelope struct {
	Version   string          `json:"version"`
	Kind      string          `json:"kind"`                 // "request", "response", "event"
	RequestID string          `json:"request_id,omitempty"` // required for request & response
	Type      string          `json:"type,omitempty"`       // "set", "read", "action"
	Params    json.RawMessage `json:"params,omitempty"`     // object for set, []string for read
	Action    string          `json:"action,omitempty"`     // for action requests
	Args      json.RawMessage `json:"args,omitempty"`       // optional action arguments
	OK        *bool           `json:"ok,omitempty"`         // response only
	Code      string          `json:"code,omitempty"`       // response only
	Message   string          `json:"message,omitempty"`    // response only
	Event     string          `json:"event,omitempty"`      // event only
	Data      json.RawMessage `json:"data,omitempty"`       // response & event payload
	Timestamp string          `json:"timestamp,omitempty"`  // RFC3339 UTC
}

func NowUTC() string {
	return time.Now().UTC().Format(time.RFC3339)
}

func NewResponseEnvelope(reqID, reqType string, ok bool, code, message string, data any) Envelope {
	var raw json.RawMessage
	if data != nil {
		if b, err := json.Marshal(data); err == nil {
			raw = b
		}
	}
	okVal := ok
	return Envelope{
		Version:   ProtocolVersion,
		Kind:      KindResponse,
		RequestID: reqID,
		Type:      reqType,
		OK:        &okVal,
		Code:      code,
		Message:   message,
		Data:      raw,
		Timestamp: NowUTC(),
	}
}

func NewEventEnvelope(eventName string, data any) Envelope {
	var raw json.RawMessage
	if data != nil {
		if b, err := json.Marshal(data); err == nil {
			raw = b
		}
	}
	return Envelope{
		Version:   ProtocolVersion,
		Kind:      KindEvent,
		Event:     eventName,
		Data:      raw,
		Timestamp: NowUTC(),
	}
}

// StagedParams holds PRISM's remote staged parameters.
type StagedParams struct {
	Configuration string  `json:"configuration"`
	TestType      string  `json:"test_type"`
	TestCategory  string  `json:"test_category"`
	Remark        string  `json:"remark"`
	Power         float64 `json:"power"`
	Doppler       bool    `json:"doppler"`
	FastUplink    bool    `json:"fast_uplink"`
	TSM           string  `json:"tsm"`
	TSMPath       string  `json:"tsm_path"`
	AttnNo        int     `json:"attn_no"`
	AttnValue     float64 `json:"attn_value"`
	SA            string  `json:"sa"`
	VSA           string  `json:"vsa"`
	Profile       string  `json:"profile"`
}

func DefaultStagedParams() StagedParams {
	return StagedParams{
		Power:   -90.0,
		AttnNo:  1,
		Profile: "Screenshot",
	}
}

func (p StagedParams) ToMap() map[string]any {
	return map[string]any{
		"configuration": p.Configuration,
		"test_type":     p.TestType,
		"test_category": p.TestCategory,
		"remark":        p.Remark,
		"power":         p.Power,
		"doppler":       p.Doppler,
		"fast_uplink":   p.FastUplink,
		"tsm":           p.TSM,
		"tsm_path":      p.TSMPath,
		"attn_no":       p.AttnNo,
		"attn_value":    p.AttnValue,
		"sa":            p.SA,
		"vsa":           p.VSA,
		"profile":       p.Profile,
	}
}

type ValidationError struct {
	Code    string
	Message string
}

func (e *ValidationError) Error() string {
	return e.Message
}

func isJSONNull(raw json.RawMessage) bool {
	return strings.TrimSpace(string(raw)) == "null"
}

func parseStrictString(raw json.RawMessage, field string) (string, *ValidationError) {
	if isJSONNull(raw) {
		return "", &ValidationError{Code: CodeInvalidParam, Message: fmt.Sprintf("parameter %q cannot be null", field)}
	}
	var s string
	if err := json.Unmarshal(raw, &s); err != nil {
		return "", &ValidationError{Code: CodeInvalidParam, Message: fmt.Sprintf("parameter %q must be a string", field)}
	}
	return s, nil
}

func parseStrictBool(raw json.RawMessage, field string) (bool, *ValidationError) {
	if isJSONNull(raw) {
		return false, &ValidationError{Code: CodeInvalidParam, Message: fmt.Sprintf("parameter %q cannot be null", field)}
	}
	var b bool
	if err := json.Unmarshal(raw, &b); err != nil {
		return false, &ValidationError{Code: CodeInvalidParam, Message: fmt.Sprintf("parameter %q must be a boolean", field)}
	}
	return b, nil
}

func parseStrictFloat(raw json.RawMessage, field string) (float64, *ValidationError) {
	if isJSONNull(raw) {
		return 0, &ValidationError{Code: CodeInvalidParam, Message: fmt.Sprintf("parameter %q cannot be null", field)}
	}
	var f float64
	if err := json.Unmarshal(raw, &f); err != nil || math.IsNaN(f) || math.IsInf(f, 0) {
		return 0, &ValidationError{Code: CodeInvalidParam, Message: fmt.Sprintf("parameter %q must be a finite number", field)}
	}
	return f, nil
}

func parseStrictInt(raw json.RawMessage, field string) (int, *ValidationError) {
	if isJSONNull(raw) {
		return 0, &ValidationError{Code: CodeInvalidParam, Message: fmt.Sprintf("parameter %q cannot be null", field)}
	}
	s := strings.TrimSpace(string(raw))
	if strings.ContainsAny(s, ".eE") {
		var f float64
		if err := json.Unmarshal(raw, &f); err != nil || math.IsNaN(f) || math.IsInf(f, 0) || f != math.Trunc(f) {
			return 0, &ValidationError{Code: CodeInvalidParam, Message: fmt.Sprintf("parameter %q must be an integer", field)}
		}
		return int(f), nil
	}
	var i int
	if err := json.Unmarshal(raw, &i); err != nil {
		return 0, &ValidationError{Code: CodeInvalidParam, Message: fmt.Sprintf("parameter %q must be an integer", field)}
	}
	return i, nil
}

func containsString(slice []string, val string) bool {
	for _, s := range slice {
		if s == val {
			return true
		}
	}
	return false
}

// ValidateAndApplySet atomically validates all fields in rawParams against caps
// and returns the updated StagedParams copy. No partial mutations occur on error.
func ValidateAndApplySet(current StagedParams, rawParams json.RawMessage, caps CapabilityData) (StagedParams, *ValidationError) {
	if len(rawParams) == 0 || isJSONNull(rawParams) {
		return current, &ValidationError{Code: CodeInvalidPacket, Message: "params object is required for SET"}
	}
	var updates map[string]json.RawMessage
	if err := json.Unmarshal(rawParams, &updates); err != nil || updates == nil {
		return current, &ValidationError{Code: CodeInvalidPacket, Message: "params must be a valid JSON object"}
	}

	next := current
	_, configUpdated := updates["configuration"]
	_, testTypeUpdated := updates["test_type"]
	_, categoryUpdated := updates["test_category"]

	for key, rawVal := range updates {
		switch key {
		case "configuration":
			v, verr := parseStrictString(rawVal, key)
			if verr != nil {
				return current, verr
			}
			if v == "" || (len(caps.Configurations) > 0 && !containsString(caps.Configurations, v)) {
				return current, &ValidationError{
					Code:    CodeInvalidParam,
					Message: fmt.Sprintf("unknown or invalid configuration %q", v),
				}
			}
			next.Configuration = v

		case "test_type":
			v, verr := parseStrictString(rawVal, key)
			if verr != nil {
				return current, verr
			}
			if v == "" {
				return current, &ValidationError{
					Code:    CodeInvalidParam,
					Message: "test_type cannot be empty",
				}
			}
			next.TestType = v

		case "test_category":
			v, verr := parseStrictString(rawVal, key)
			if verr != nil {
				return current, verr
			}
			next.TestCategory = v

		case "remark":
			v, verr := parseStrictString(rawVal, key)
			if verr != nil {
				return current, verr
			}
			if len(v) > 2000 {
				return current, &ValidationError{
					Code:    CodeInvalidParam,
					Message: "remark exceeds maximum length of 2000 characters",
				}
			}
			next.Remark = v

		case "power":
			v, verr := parseStrictFloat(rawVal, key)
			if verr != nil {
				return current, verr
			}
			if v < -150.0 || v > 50.0 {
				return current, &ValidationError{
					Code:    CodeInvalidParam,
					Message: fmt.Sprintf("power %.2f out of range [-150, 50]", v),
				}
			}
			next.Power = v

		case "doppler":
			v, verr := parseStrictBool(rawVal, key)
			if verr != nil {
				return current, verr
			}
			next.Doppler = v

		case "fast_uplink":
			v, verr := parseStrictBool(rawVal, key)
			if verr != nil {
				return current, verr
			}
			next.FastUplink = v

		case "tsm":
			v, verr := parseStrictString(rawVal, key)
			if verr != nil {
				return current, verr
			}
			if v == "" || (len(caps.TSMs) > 0 && !containsString(caps.TSMs, v)) {
				return current, &ValidationError{
					Code:    CodeInvalidParam,
					Message: fmt.Sprintf("unknown or invalid tsm %q", v),
				}
			}
			next.TSM = v

		case "tsm_path":
			v, verr := parseStrictString(rawVal, key)
			if verr != nil {
				return current, verr
			}
			if strings.TrimSpace(v) == "" || len(v) > 256 {
				return current, &ValidationError{
					Code:    CodeInvalidParam,
					Message: "tsm_path must be a non-empty string (max 256 chars)",
				}
			}
			next.TSMPath = v

		case "attn_no":
			v, verr := parseStrictInt(rawVal, key)
			if verr != nil {
				return current, verr
			}
			if v != 1 && v != 2 {
				return current, &ValidationError{
					Code:    CodeInvalidParam,
					Message: fmt.Sprintf("attn_no must be 1 or 2, got %d", v),
				}
			}
			next.AttnNo = v

		case "attn_value":
			v, verr := parseStrictFloat(rawVal, key)
			if verr != nil {
				return current, verr
			}
			if v < 0.0 || v > 120.0 {
				return current, &ValidationError{
					Code:    CodeInvalidParam,
					Message: fmt.Sprintf("attn_value %.2f out of range [0, 120]", v),
				}
			}
			next.AttnValue = v

		case "sa":
			v, verr := parseStrictString(rawVal, key)
			if verr != nil {
				return current, verr
			}
			if v == "" || (len(caps.SAs) > 0 && !containsString(caps.SAs, v)) {
				return current, &ValidationError{
					Code:    CodeInvalidParam,
					Message: fmt.Sprintf("unknown or invalid sa %q", v),
				}
			}
			next.SA = v

		case "vsa":
			v, verr := parseStrictString(rawVal, key)
			if verr != nil {
				return current, verr
			}
			if v == "" || (len(caps.VSAs) > 0 && !containsString(caps.VSAs, v)) {
				return current, &ValidationError{
					Code:    CodeInvalidParam,
					Message: fmt.Sprintf("unknown or invalid vsa %q", v),
				}
			}
			next.VSA = v

		case "profile":
			v, verr := parseStrictString(rawVal, key)
			if verr != nil {
				return current, verr
			}
			if !containsString(ScreenshotProfiles, v) {
				return current, &ValidationError{
					Code:    CodeInvalidParam,
					Message: fmt.Sprintf("unknown or invalid profile %q", v),
				}
			}
			next.Profile = v

		default:
			return current, &ValidationError{
				Code:    CodeUnknownParam,
				Message: fmt.Sprintf("unknown parameter %q", key),
			}
		}
	}

	// Cross-field clearing & validation when configuration / test_type / test_category interact.
	if configUpdated && !testTypeUpdated && next.TestType != "" {
		allowed := caps.TestsByConfig[next.Configuration]
		if len(caps.TestsByConfig) > 0 && !containsString(allowed, next.TestType) {
			next.TestType = ""
			next.TestCategory = ""
		}
	}

	if next.TestType != "" {
		if next.Configuration != "" {
			allowedTests := caps.TestsByConfig[next.Configuration]
			if len(caps.TestsByConfig) > 0 && !containsString(allowedTests, next.TestType) {
				return current, &ValidationError{
					Code:    CodeInvalidParam,
					Message: fmt.Sprintf("test_type %q is not valid for configuration %q", next.TestType, next.Configuration),
				}
			}
		} else if len(caps.AllTestTypes) > 0 && !containsString(caps.AllTestTypes, next.TestType) {
			return current, &ValidationError{
				Code:    CodeInvalidParam,
				Message: fmt.Sprintf("unknown test_type %q", next.TestType),
			}
		}
	}

	if (configUpdated || testTypeUpdated) && !categoryUpdated && next.TestCategory != "" {
		allowedCats := caps.AllowedCategoriesFor(next.Configuration, next.TestType)
		if !containsString(allowedCats, next.TestCategory) {
			next.TestCategory = ""
		}
	}

	if categoryUpdated && next.TestCategory != "" && next.TestType != "" {
		allowedCats, hasExplicit := caps.HasExplicitCategories(next.Configuration, next.TestType)
		if hasExplicit && !containsString(allowedCats, next.TestCategory) {
			return current, &ValidationError{
				Code:    CodeInvalidParam,
				Message: fmt.Sprintf("test_category %q is not valid for test_type %q", next.TestCategory, next.TestType),
			}
		}
	}

	return next, nil
}
