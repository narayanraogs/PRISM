package remote

import (
	"encoding/json"
	"strings"
	"testing"
)

func sampleCaps() CapabilityData {
	return CapabilityData{
		Satellite:       "TestSat-1",
		SystemName:      "PRISM",
		TestPhase:       "TVAC",
		SoftwareVersion: "v1.2.3",
		Configurations:  []string{"CfgA", "CfgB"},
		ConfigTypes:     map[string]string{"CfgA": "Tx", "CfgB": "Rx"},
		UplinkConfigs:   []string{"CfgB"},
		TSMs:            []string{"TSM-1"},
		SAs:             []string{"SA-1", "VSA-1"},
		VSAs:            []string{"VSA-1"},
		AllTestTypes:    []string{"Gain", "Harmonics", "Sensitivity"},
		TestsByConfig: map[string][]string{
			"CfgA": {"Gain", "Harmonics"},
			"CfgB": {"Sensitivity"},
		},
		CategoriesByTest: map[string][]string{
			"Sensitivity": {"Low", "High"},
		},
		CategoriesByConfigTest: map[string]map[string][]string{
			"CfgA": {
				"Gain":      {},
				"Harmonics": {},
			},
			"CfgB": {
				"Sensitivity": {"Low", "High"},
			},
		},
		AvailableConfigs: []ConfigCapability{
			{
				ConfigName: "CfgA",
				ConfigType: "Tx",
				Tests: []ConfigTestCapability{
					{TestType: "Gain", TestCategories: []string{}},
					{TestType: "Harmonics", TestCategories: []string{}},
				},
			},
			{
				ConfigName: "CfgB",
				ConfigType: "Rx",
				Tests: []ConfigTestCapability{
					{TestType: "Sensitivity", TestCategories: []string{"Low", "High"}},
				},
			},
		},
	}
}

func TestAllowlist(t *testing.T) {
	if IsIPAllowed("127.0.0.1", nil) {
		t.Fatal("empty allowlist must reject")
	}
	if !IsIPAllowed("::ffff:127.0.0.1", []string{"127.0.0.1"}) {
		t.Fatal("IPv4-mapped IPv6 loopback should match 127.0.0.1")
	}
	if !IsIPAllowed("172.20.14.9", []string{"127.0.0.1", "172.20.*"}) {
		t.Fatal("wildcard prefix 172.20.* should match")
	}
	if IsIPAllowed("172.21.14.9", []string{"127.0.0.1", "172.20.*"}) {
		t.Fatal("172.21.14.9 must not match 172.20.*")
	}
	if !IsIPAllowed("10.10.5.4", []string{"10.10.0.0/16"}) {
		t.Fatal("CIDR 10.10.0.0/16 should match")
	}
	if !IsIPAllowed("192.168.1.50", []string{"*"}) {
		t.Fatal("wildcard * should match any IP")
	}
	if got := ExtractClientIP("[::ffff:192.168.1.10]:54321"); got != "192.168.1.10" {
		t.Fatalf("ExtractClientIP got %q, want 192.168.1.10", got)
	}
}

func TestDescribeDeterministicHash(t *testing.T) {
	caps := sampleCaps()
	m1 := BuildDescribeManifest(caps)
	m2 := BuildDescribeManifest(caps)

	if m1.CapabilitiesHash == "" || !strings.HasPrefix(m1.CapabilitiesHash, "sha256:") {
		t.Fatalf("expected sha256 capabilities hash, got %q", m1.CapabilitiesHash)
	}
	if m1.CapabilitiesHash != m2.CapabilitiesHash {
		t.Fatalf("expected deterministic hash, got %q vs %q", m1.CapabilitiesHash, m2.CapabilitiesHash)
	}

	caps.TestPhase = "Ambient"
	m3 := BuildDescribeManifest(caps)
	if m3.CapabilitiesHash == m1.CapabilitiesHash {
		t.Fatal("expected capabilities hash to change when test_phase changes")
	}

	if !m1.Events[EventTestFailed].Terminal || !m1.Events[EventTestFailed].IsError {
		t.Fatal("test_failed must be marked terminal and is_error")
	}
	if !m1.Events[EventResultsReady].Terminal || m1.Events[EventResultsReady].IsError {
		t.Fatal("results_ready must be terminal and not is_error")
	}
	if !m1.Actions[ActionDescribe].ReadOnly || !m1.Actions[ActionCheckData].ReadOnly {
		t.Fatal("describe and check_data must be marked read_only")
	}
}

func TestValidateAndApplySetAtomicity(t *testing.T) {
	caps := sampleCaps()
	cur := DefaultStagedParams()

	// Valid SET
	next, verr := ValidateAndApplySet(cur, json.RawMessage(`{
		"configuration": "CfgB",
		"test_type": "Sensitivity",
		"test_category": "High",
		"power": -85.5,
		"doppler": true,
		"attn_no": 2
	}`), caps)
	if verr != nil {
		t.Fatalf("unexpected error: %+v", verr)
	}
	if next.Configuration != "CfgB" || next.TestCategory != "High" || next.AttnNo != 2 || !next.Doppler {
		t.Fatalf("unexpected params after valid SET: %+v", next)
	}

	// Atomicity check on UNKNOWN_PARAM
	afterErr, verr := ValidateAndApplySet(next, json.RawMessage(`{
		"power": -50,
		"unknown_key": "x"
	}`), caps)
	if verr == nil || verr.Code != CodeUnknownParam {
		t.Fatalf("expected UNKNOWN_PARAM, got %+v", verr)
	}
	if afterErr != next {
		t.Fatal("partial mutation occurred on UNKNOWN_PARAM error")
	}

	// Strict type check: integer attn_no cannot be float or string
	if _, verr := ValidateAndApplySet(next, json.RawMessage(`{"attn_no": "1"}`), caps); verr == nil || verr.Code != CodeInvalidParam {
		t.Fatalf("expected INVALID_PARAM for string attn_no, got %+v", verr)
	}
	if _, verr := ValidateAndApplySet(next, json.RawMessage(`{"attn_no": 1.5}`), caps); verr == nil || verr.Code != CodeInvalidParam {
		t.Fatalf("expected INVALID_PARAM for float attn_no, got %+v", verr)
	}
	if _, verr := ValidateAndApplySet(next, json.RawMessage(`{"power": null}`), caps); verr == nil || verr.Code != CodeInvalidParam {
		t.Fatalf("expected INVALID_PARAM for null value, got %+v", verr)
	}

	// Switching configuration clears incompatible test_type and test_category
	switched, verr := ValidateAndApplySet(next, json.RawMessage(`{"configuration": "CfgA"}`), caps)
	if verr != nil {
		t.Fatalf("unexpected error switching configuration: %+v", verr)
	}
	if switched.Configuration != "CfgA" || switched.TestType != "" || switched.TestCategory != "" {
		t.Fatalf("expected incompatible test_type/test_category cleared, got %+v", switched)
	}

	// Uncategorized test must reject bogus non-empty category
	if _, verr := ValidateAndApplySet(switched, json.RawMessage(`{"test_type": "Gain", "test_category": "Bogus"}`), caps); verr == nil || verr.Code != CodeInvalidParam {
		t.Fatalf("expected INVALID_PARAM for invalid category on uncategorized test, got %+v", verr)
	}
}

func TestBuildReadSnapshot(t *testing.T) {
	caps := sampleCaps()
	staged := DefaultStagedParams()
	run := RunSnapshot{State: StateIDLE}

	all, verr := BuildReadSnapshot(caps, staged, run, nil)
	if verr != nil {
		t.Fatalf("unexpected error reading all keys: %+v", verr)
	}
	if len(all) != 34 {
		t.Fatalf("expected 34 read keys, got %d", len(all))
	}
	for k, v := range all {
		if v == nil {
			t.Fatalf("read key %q must never be nil", k)
		}
	}

	sub, verr := BuildReadSnapshot(caps, staged, run, []string{"software", "state", "local_busy"})
	if verr != nil {
		t.Fatalf("unexpected error reading subset: %+v", verr)
	}
	if len(sub) != 3 || sub["software"] != SoftwareID || sub["state"] != StateIDLE {
		t.Fatalf("unexpected subset response: %+v", sub)
	}

	if _, verr := BuildReadSnapshot(caps, staged, run, []string{"non_existent"}); verr == nil || verr.Code != CodeUnknownParam {
		t.Fatalf("expected UNKNOWN_PARAM, got %+v", verr)
	}
}
