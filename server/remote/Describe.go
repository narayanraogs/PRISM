package remote

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"prismServer/database"
	"prismServer/utils"
	"sort"
	"strings"
)

type ConfigTestCapability struct {
	TestType       string   `json:"test_type"`
	TestCategories []string `json:"test_categories"`
}

type ConfigCapability struct {
	ConfigName string                 `json:"config_name"`
	ConfigType string                 `json:"config_type"`
	Tests      []ConfigTestCapability `json:"tests"`
}

type CapabilityData struct {
	Satellite              string
	SystemName             string
	TestPhase              string
	SoftwareVersion        string
	Configurations         []string
	ConfigTypes            map[string]string
	UplinkConfigs          []string
	TSMs                   []string
	SAs                    []string
	VSAs                   []string
	AllTestTypes           []string
	TestsByConfig          map[string][]string
	CategoriesByTest       map[string][]string
	CategoriesByConfigTest map[string]map[string][]string
	AvailableConfigs       []ConfigCapability
}

func (c CapabilityData) AllowedCategoriesFor(config, testType string) []string {
	if config != "" {
		if byTest, ok := c.CategoriesByConfigTest[config]; ok {
			if cats, ok := byTest[testType]; ok {
				return cats
			}
		}
	}
	if cats, ok := c.CategoriesByTest[testType]; ok {
		return cats
	}
	return nil
}

// HasCategorizedOnlyCheck returns true if (config, testType) exists in the DB and
// has explicit category restrictions (empty or non-empty).
func (c CapabilityData) HasExplicitCategories(config, testType string) ([]string, bool) {
	if config != "" {
		if byTest, ok := c.CategoriesByConfigTest[config]; ok {
			if cats, ok := byTest[testType]; ok {
				return cats, true
			}
		}
		return nil, false
	}
	if cats, ok := c.CategoriesByTest[testType]; ok {
		return cats, true
	}
	return nil, false
}

func LoadCapabilityDataFromDB() CapabilityData {
	caps := CapabilityData{
		Satellite:              utils.GetSatelliteName(),
		SystemName:             utils.GetSystemName(),
		TestPhase:              utils.GetTestPhase(),
		SoftwareVersion:        utils.GetSoftwareVersion(),
		Configurations:         []string{},
		ConfigTypes:            map[string]string{},
		UplinkConfigs:          []string{},
		TSMs:                   []string{},
		SAs:                    []string{},
		VSAs:                   []string{},
		AllTestTypes:           []string{},
		TestsByConfig:          map[string][]string{},
		CategoriesByTest:       map[string][]string{},
		CategoriesByConfigTest: map[string]map[string][]string{},
		AvailableConfigs:       []ConfigCapability{},
	}

	if !database.IsConnected() {
		return caps
	}

	if tp, ok := database.GetSelectedTestPhase(); ok && tp != "" {
		caps.TestPhase = tp
	}

	if cfgsWithTypes, ok := database.GetAllConfigurationsWithTypes(); ok {
		for _, entry := range cfgsWithTypes {
			parts := strings.SplitN(entry, ";", 2)
			if len(parts) == 2 {
				cfgType := strings.TrimSpace(parts[0])
				cfgName := strings.TrimSpace(parts[1])
				if cfgName != "" {
					caps.Configurations = append(caps.Configurations, cfgName)
					caps.ConfigTypes[cfgName] = cfgType
				}
			}
		}
	} else if cfgs, ok := database.GetAllConfigurations(); ok {
		caps.Configurations = append(caps.Configurations, cfgs...)
	}
	caps.Configurations = uniqueSorted(caps.Configurations)

	if uplinks, ok := database.GetConfigsForUplink(); ok {
		caps.UplinkConfigs = uniqueSorted(uplinks)
	}
	if tsms, ok := database.GetTSMList(); ok {
		caps.TSMs = uniqueSorted(tsms)
	}
	if sas, ok := database.GetSAAndVSAList(); ok {
		caps.SAs = uniqueSorted(sas)
	}
	if vsas, ok := database.GetVSAList(); ok {
		caps.VSAs = uniqueSorted(vsas)
	}

	allTestSet := map[string]struct{}{}
	catByTestSet := map[string]map[string]struct{}{}

	for _, cfgName := range caps.Configurations {
		testEntries, _ := database.GetTestsForConfig(cfgName)
		testTypeSet := map[string]struct{}{}
		catByTestForCfg := map[string]map[string]struct{}{}

		for _, raw := range testEntries {
			parts := strings.SplitN(raw, ";", 2)
			tType := strings.TrimSpace(parts[0])
			tCat := ""
			if len(parts) == 2 {
				tCat = strings.TrimSpace(parts[1])
			}
			if tType == "" {
				continue
			}
			allTestSet[tType] = struct{}{}
			testTypeSet[tType] = struct{}{}

			if _, ok := catByTestForCfg[tType]; !ok {
				catByTestForCfg[tType] = map[string]struct{}{}
			}
			if _, ok := catByTestSet[tType]; !ok {
				catByTestSet[tType] = map[string]struct{}{}
			}
			if tCat != "" {
				catByTestForCfg[tType][tCat] = struct{}{}
				catByTestSet[tType][tCat] = struct{}{}
			}
		}

		cfgTests := setToSortedSlice(testTypeSet)
		caps.TestsByConfig[cfgName] = cfgTests

		cfgCatMap := map[string][]string{}
		cfgTestCaps := make([]ConfigTestCapability, 0, len(cfgTests))
		for _, tType := range cfgTests {
			cats := setToSortedSlice(catByTestForCfg[tType])
			cfgCatMap[tType] = cats
			cfgTestCaps = append(cfgTestCaps, ConfigTestCapability{
				TestType:       tType,
				TestCategories: cats,
			})
		}
		caps.CategoriesByConfigTest[cfgName] = cfgCatMap
		caps.AvailableConfigs = append(caps.AvailableConfigs, ConfigCapability{
			ConfigName: cfgName,
			ConfigType: caps.ConfigTypes[cfgName],
			Tests:      cfgTestCaps,
		})
	}

	caps.AllTestTypes = setToSortedSlice(allTestSet)
	for tType, catSet := range catByTestSet {
		cats := setToSortedSlice(catSet)
		if len(cats) > 0 {
			caps.CategoriesByTest[tType] = cats
		}
	}

	return caps
}

func uniqueSorted(in []string) []string {
	m := make(map[string]struct{}, len(in))
	for _, s := range in {
		s = strings.TrimSpace(s)
		if s != "" {
			m[s] = struct{}{}
		}
	}
	return setToSortedSlice(m)
}

func setToSortedSlice(m map[string]struct{}) []string {
	out := make([]string, 0, len(m))
	for k := range m {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}

// Describe Schema types (Section 4.6)

type ParamSchema struct {
	Type          string                       `json:"type"`
	Description   string                       `json:"description"`
	Default       any                          `json:"default,omitempty"`
	Enum          []any                        `json:"enum,omitempty"`
	AllowEmpty    bool                         `json:"allow_empty,omitempty"`
	Min           *float64                     `json:"min,omitempty"`
	Max           *float64                     `json:"max,omitempty"`
	MaxLength     *int                         `json:"max_length,omitempty"`
	DependsOn     string                       `json:"depends_on,omitempty"`
	EnumByParent  map[string][]string          `json:"enum_by_parent,omitempty"`
	ValueMetadata map[string]map[string]string `json:"value_metadata,omitempty"`
}

type ReadKeySchema struct {
	Type        string `json:"type"`
	Category    string `json:"category"`
	Description string `json:"description"`
}

type ArgSchema struct {
	Type        string   `json:"type"`
	Required    bool     `json:"required"`
	Min         *float64 `json:"min,omitempty"`
	Max         *float64 `json:"max,omitempty"`
	Enum        []any    `json:"enum,omitempty"`
	Description string   `json:"description"`
}

type ActionSchema struct {
	Description   string               `json:"description"`
	ReadOnly      bool                 `json:"read_only,omitempty"`
	AllowedStates []string             `json:"allowed_states,omitempty"`
	Args          map[string]ArgSchema `json:"args"`
	ResultFields  []string             `json:"result_fields,omitempty"`
}

type EventSchema struct {
	Description string   `json:"description"`
	Terminal    bool     `json:"terminal,omitempty"`
	IsError     bool     `json:"is_error,omitempty"`
	DataFields  []string `json:"data_fields,omitempty"`
}

type DescribeManifest struct {
	ProtocolVersion  string                   `json:"protocol_version"`
	Software         string                   `json:"software"`
	SoftwareVersion  string                   `json:"software_version"`
	SystemName       string                   `json:"system_name"`
	Satellite        string                   `json:"satellite,omitempty"`
	TestPhase        string                   `json:"test_phase,omitempty"`
	CapabilitiesHash string                   `json:"capabilities_hash,omitempty"`
	SetParams        map[string]ParamSchema   `json:"set_params"`
	ReadKeys         map[string]ReadKeySchema `json:"read_keys"`
	Actions          map[string]ActionSchema  `json:"actions"`
	Events           map[string]EventSchema   `json:"events"`
}

func floatPtr(v float64) *float64 { return &v }
func intPtr(v int) *int           { return &v }

func stringsToAny(in []string) []any {
	if len(in) == 0 {
		return nil
	}
	out := make([]any, len(in))
	for i, s := range in {
		out[i] = s
	}
	return out
}

func BuildDescribeManifest(caps CapabilityData) DescribeManifest {
	cfgMeta := make(map[string]map[string]string, len(caps.Configurations))
	for _, cfg := range caps.Configurations {
		if t, ok := caps.ConfigTypes[cfg]; ok && t != "" {
			cfgMeta[cfg] = map[string]string{"config_type": t}
		}
	}

	allStates := []string{StateIDLE, StateRUNNING, StatePROCESSING, StateCOMPLETED, StateFAILED}
	idleStates := []string{StateIDLE, StateCOMPLETED, StateFAILED}

	m := DescribeManifest{
		ProtocolVersion: ProtocolVersion,
		Software:        SoftwareID,
		SoftwareVersion: caps.SoftwareVersion,
		SystemName:      caps.SystemName,
		Satellite:       caps.Satellite,
		TestPhase:       caps.TestPhase,
		SetParams: map[string]ParamSchema{
			"configuration": {
				Type:          "string",
				Description:   "Spacecraft payload/RF configuration name from database",
				Default:       "",
				Enum:          stringsToAny(caps.Configurations),
				ValueMetadata: cfgMeta,
			},
			"test_type": {
				Type:         "string",
				Description:  "Automated test type belonging to the selected configuration",
				Default:      "",
				Enum:         stringsToAny(caps.AllTestTypes),
				DependsOn:    "configuration",
				EnumByParent: caps.TestsByConfig,
			},
			"test_category": {
				Type:         "string",
				Description:  "Sub-category for test_type (empty if test has no category)",
				Default:      "",
				AllowEmpty:   true,
				DependsOn:    "test_type",
				EnumByParent: caps.CategoriesByTest,
			},
			"remark": {
				Type:        "string",
				Description: "Operator/CORE remark recorded in the test report",
				Default:     "",
				MaxLength:   intPtr(2000),
			},
			"power": {
				Type:        "number",
				Description: "Nominal RF input/uplink power in dBm",
				Default:     -90.0,
				Min:         floatPtr(-150.0),
				Max:         floatPtr(50.0),
			},
			"doppler": {
				Type:        "boolean",
				Description: "Enable Doppler compensation during RF uplink",
				Default:     false,
			},
			"fast_uplink": {
				Type:        "boolean",
				Description: "Use fast RF uplink sequence without full verification",
				Default:     false,
			},
			"tsm": {
				Type:        "string",
				Description: "Test Switch Matrix (TSM) device identifier",
				Default:     "",
				Enum:        stringsToAny(caps.TSMs),
			},
			"tsm_path": {
				Type:        "string",
				Description: "TSM switch path mnemonic or route string",
				Default:     "",
				MaxLength:   intPtr(256),
			},
			"attn_no": {
				Type:        "integer",
				Description: "TSM attenuator channel number (1 or 2)",
				Default:     1,
				Enum:        []any{1, 2},
				Min:         floatPtr(1),
				Max:         floatPtr(2),
			},
			"attn_value": {
				Type:        "number",
				Description: "TSM attenuation setting in dB",
				Default:     0.0,
				Min:         floatPtr(0.0),
				Max:         floatPtr(120.0),
			},
			"sa": {
				Type:        "string",
				Description: "Spectrum Analyzer / VSA device identifier for spectrum dump",
				Default:     "",
				Enum:        stringsToAny(caps.SAs),
			},
			"vsa": {
				Type:        "string",
				Description: "Vector Signal Analyzer device identifier for screenshot capture",
				Default:     "",
				Enum:        stringsToAny(caps.VSAs),
			},
			"profile": {
				Type:        "string",
				Description: "VSA screenshot trace/window capture profile",
				Default:     "Screenshot",
				Enum:        stringsToAny(ScreenshotProfiles),
			},
		},
		ReadKeys: map[string]ReadKeySchema{
			"configuration":     {Type: "string", Category: "param", Description: "Staged configuration"},
			"test_type":         {Type: "string", Category: "param", Description: "Staged test type"},
			"test_category":     {Type: "string", Category: "param", Description: "Staged test category"},
			"remark":            {Type: "string", Category: "param", Description: "Staged test remark"},
			"power":             {Type: "number", Category: "param", Description: "Staged nominal RF power (dBm)"},
			"doppler":           {Type: "boolean", Category: "param", Description: "Staged Doppler compensation flag"},
			"fast_uplink":       {Type: "boolean", Category: "param", Description: "Staged fast uplink flag"},
			"tsm":               {Type: "string", Category: "param", Description: "Staged TSM device name"},
			"tsm_path":          {Type: "string", Category: "param", Description: "Staged TSM switch path"},
			"attn_no":           {Type: "integer", Category: "param", Description: "Staged TSM attenuator channel"},
			"attn_value":        {Type: "number", Category: "param", Description: "Staged TSM attenuation (dB)"},
			"sa":                {Type: "string", Category: "param", Description: "Staged Spectrum Analyzer device name"},
			"vsa":               {Type: "string", Category: "param", Description: "Staged VSA device name"},
			"profile":           {Type: "string", Category: "param", Description: "Staged VSA screenshot profile"},
			"software":          {Type: "string", Category: "identity", Description: "Host software identifier"},
			"software_version":  {Type: "string", Category: "identity", Description: "Host software version"},
			"satellite":         {Type: "string", Category: "identity", Description: "Active satellite name"},
			"system_name":       {Type: "string", Category: "identity", Description: "Checkout station name"},
			"test_phase":        {Type: "string", Category: "identity", Description: "Active test phase"},
			"available_configs": {Type: "array", Category: "capability", Description: "Available configurations and their supported tests"},
			"uplink_configs":    {Type: "array", Category: "capability", Description: "Configurations supporting RF uplink/removal"},
			"available_tsms":    {Type: "array", Category: "capability", Description: "Available TSM device identifiers"},
			"available_sas":     {Type: "array", Category: "capability", Description: "Available Spectrum Analyzer/VSA device identifiers"},
			"available_vsas":    {Type: "array", Category: "capability", Description: "Available VSA device identifiers"},
			"state":             {Type: "string", Category: "state", Description: "IDLE | RUNNING | PROCESSING | COMPLETED | FAILED"},
			"active_action":     {Type: "string", Category: "state", Description: "Active or last executed remote action"},
			"session_id":        {Type: "string", Category: "state", Description: "Active or last remote session ID"},
			"test_id":           {Type: "integer", Category: "state", Description: "Active or last persisted results database TestID"},
			"current_test":      {Type: "string", Category: "state", Description: "Currently executing test name"},
			"current_step":      {Type: "string", Category: "state", Description: "Current execution engine step"},
			"progress_percent":  {Type: "number", Category: "state", Description: "Approximate measurement step completion percent (0-100)"},
			"elapsed_ms":        {Type: "integer", Category: "state", Description: "Elapsed time of active operation in milliseconds"},
			"local_busy":        {Type: "boolean", Category: "state", Description: "True if a local operator operation is currently running"},
			"last_error":        {Type: "string", Category: "state", Description: "Last fatal error message, if any"},
		},
		Actions: map[string]ActionSchema{
			ActionDescribe: {
				Description:   "Return self-describing PRISM capability schema",
				ReadOnly:      true,
				AllowedStates: allStates,
				Args:          map[string]ArgSchema{},
			},
			ActionStartTest: {
				Description:   "Start automated test using staged parameters (or optional args)",
				ReadOnly:      false,
				AllowedStates: idleStates,
				Args: map[string]ArgSchema{
					"configuration": {Type: "string", Required: false, Description: "Configuration name override"},
					"test_type":     {Type: "string", Required: false, Description: "Test type override"},
					"test_category": {Type: "string", Required: false, Description: "Test category override"},
					"remark":        {Type: "string", Required: false, Description: "Report remark override"},
					"power":         {Type: "number", Required: false, Description: "Nominal RF power (dBm) override"},
				},
				ResultFields: []string{"session_id", "active_action", "configuration", "test_type", "test_category", "state", "started_at"},
			},
			ActionStopTest: {
				Description:   "Initiate non-blocking graceful abort of active remote test or uplink",
				ReadOnly:      false,
				AllowedStates: []string{StateRUNNING},
				Args:          map[string]ArgSchema{},
				ResultFields:  []string{"session_id", "active_action", "state"},
			},
			ActionRFUplink: {
				Description:   "Perform automated RF uplink for staged configuration",
				ReadOnly:      false,
				AllowedStates: idleStates,
				Args: map[string]ArgSchema{
					"configuration": {Type: "string", Required: false, Description: "Uplink configuration override"},
					"power":         {Type: "number", Required: false, Description: "Nominal RF uplink power (dBm)"},
					"doppler":       {Type: "boolean", Required: false, Description: "Enable Doppler compensation"},
					"fast_uplink":   {Type: "boolean", Required: false, Description: "Enable fast uplink"},
				},
				ResultFields: []string{"session_id", "active_action", "configuration", "test_type", "test_category", "state", "started_at"},
			},
			ActionRemoveRFUplink: {
				Description:   "Perform automated RF uplink removal for staged configuration",
				ReadOnly:      false,
				AllowedStates: idleStates,
				Args: map[string]ArgSchema{
					"configuration": {Type: "string", Required: false, Description: "Uplink configuration override"},
				},
				ResultFields: []string{"session_id", "active_action", "configuration", "test_type", "state", "started_at"},
			},
			ActionRouteTSM: {
				Description:   "Switch Test Switch Matrix (TSM) RF path",
				ReadOnly:      false,
				AllowedStates: idleStates,
				Args: map[string]ArgSchema{
					"tsm":      {Type: "string", Required: false, Description: "TSM device name override"},
					"tsm_path": {Type: "string", Required: false, Description: "TSM switch path mnemonic override"},
				},
				ResultFields: []string{"tsm", "tsm_path", "status", "driver_message"},
			},
			ActionSetTSMAttn: {
				Description:   "Set TSM programmable attenuator value",
				ReadOnly:      false,
				AllowedStates: idleStates,
				Args: map[string]ArgSchema{
					"tsm":        {Type: "string", Required: false, Description: "TSM device name override"},
					"attn_no":    {Type: "integer", Required: false, Description: "Attenuator channel (1 or 2)", Min: floatPtr(1), Max: floatPtr(2)},
					"attn_value": {Type: "number", Required: false, Description: "Attenuation value (dB)", Min: floatPtr(0), Max: floatPtr(120)},
				},
				ResultFields: []string{"tsm", "attn_no", "attn_value", "status", "driver_message"},
			},
			ActionSpectrumDump: {
				Description:   "Capture Spectrum Analyzer screenshot/dump",
				ReadOnly:      false,
				AllowedStates: idleStates,
				Args: map[string]ArgSchema{
					"sa": {Type: "string", Required: false, Description: "Spectrum Analyzer device name override"},
				},
				ResultFields: []string{"sa", "format", "encoding", "image_base64"},
			},
			ActionScreenshot: {
				Description:   "Capture Vector Signal Analyzer screenshot for selected profile",
				ReadOnly:      false,
				AllowedStates: idleStates,
				Args: map[string]ArgSchema{
					"vsa":     {Type: "string", Required: false, Description: "VSA device name override"},
					"profile": {Type: "string", Required: false, Description: "Screenshot profile override"},
				},
				ResultFields: []string{"vsa", "profile", "format", "encoding", "image_base64"},
			},
			ActionCheckData: {
				Description:   "Return finalized result summary for latest remote test or specified test_id/filter",
				ReadOnly:      true,
				AllowedStates: idleStates,
				Args: map[string]ArgSchema{
					"test_id":       {Type: "integer", Required: false, Min: floatPtr(1), Description: "Specific resultsDB TestID to inspect"},
					"configuration": {Type: "string", Required: false, Description: "Filter latest result by configuration"},
					"test_type":     {Type: "string", Required: false, Description: "Filter latest result by test_type"},
					"test_category": {Type: "string", Required: false, Description: "Filter latest result by test_category"},
				},
				ResultFields: []string{"session_id", "test_id", "active_action", "configuration", "test_type", "test_category", "status", "summary", "remark", "tables", "pre_req_tm", "log_tm", "test_info", "pdf_path", "csv_path", "duration_ms"},
			},
			ActionResetParams: {
				Description:   "Reset staged remote parameters to defaults",
				ReadOnly:      false,
				AllowedStates: idleStates,
				Args:          map[string]ArgSchema{},
				ResultFields:  []string{"params"},
			},
		},
		Events: map[string]EventSchema{
			EventConnected: {
				Description: "Initial identity, capability hash, and state snapshot sent on WebSocket connect",
				Terminal:    false,
				IsError:     false,
				DataFields:  []string{"protocol_version", "software", "software_version", "satellite", "system_name", "test_phase", "capabilities_hash", "state", "active_action", "session_id", "test_id", "local_busy", "params"},
			},
			EventCapabilitiesChanged: {
				Description: "Emitted when active test phase or database profiles change while CORE is connected",
				Terminal:    false,
				IsError:     false,
				DataFields:  []string{"reason"},
			},
			EventTestStarted: {
				Description: "Emitted when an automated PRISM test or RF uplink operation starts",
				Terminal:    false,
				IsError:     false,
				DataFields:  []string{"session_id", "active_action", "configuration", "test_type", "test_category", "state", "started_at"},
			},
			EventTestProgress: {
				Description: "Periodic progress notification emitted during automated test execution",
				Terminal:    false,
				IsError:     false,
				DataFields:  []string{"session_id", "configuration", "test_type", "test_category", "current_step", "progress_percent", "measurement_steps", "measurement_status", "error_message"},
			},
			EventResultsReady: {
				Description: "Emitted when test finishes cleanly with finalized database summary",
				Terminal:    true,
				IsError:     false,
				DataFields:  []string{"session_id", "test_id", "active_action", "configuration", "test_type", "test_category", "status", "summary", "remark", "tables", "pre_req_tm", "log_tm", "test_info", "pdf_path", "csv_path", "duration_ms"},
			},
			EventTestFailed: {
				Description: "Emitted if the remote test fails, aborts, or times out",
				Terminal:    true,
				IsError:     true,
				DataFields:  []string{"session_id", "test_id", "active_action", "configuration", "test_type", "test_category", "error"},
			},
		},
	}

	m.CapabilitiesHash = ComputeCapabilitiesHash(m)
	return m
}

func ComputeCapabilitiesHash(m DescribeManifest) string {
	m.CapabilitiesHash = ""
	raw, err := json.Marshal(m)
	if err != nil {
		return ""
	}
	sum := sha256.Sum256(raw)
	return "sha256:" + hex.EncodeToString(sum[:])
}

// RunSnapshot carries runtime read_keys state for BuildReadSnapshot.
type RunSnapshot struct {
	State           string
	ActiveAction    string
	SessionID       string
	TestID          int64
	CurrentTest     string
	CurrentStep     string
	ProgressPercent float64
	ElapsedMS       int64
	LocalBusy       bool
	LastError       string
}

func BuildAllReadValues(caps CapabilityData, staged StagedParams, run RunSnapshot) map[string]any {
	availConfigs := caps.AvailableConfigs
	if availConfigs == nil {
		availConfigs = []ConfigCapability{}
	}
	uplinks := caps.UplinkConfigs
	if uplinks == nil {
		uplinks = []string{}
	}
	tsms := caps.TSMs
	if tsms == nil {
		tsms = []string{}
	}
	sas := caps.SAs
	if sas == nil {
		sas = []string{}
	}
	vsas := caps.VSAs
	if vsas == nil {
		vsas = []string{}
	}

	m := staged.ToMap()
	m["software"] = SoftwareID
	m["software_version"] = caps.SoftwareVersion
	m["satellite"] = caps.Satellite
	m["system_name"] = caps.SystemName
	m["test_phase"] = caps.TestPhase
	m["available_configs"] = availConfigs
	m["uplink_configs"] = uplinks
	m["available_tsms"] = tsms
	m["available_sas"] = sas
	m["available_vsas"] = vsas
	m["state"] = run.State
	m["active_action"] = run.ActiveAction
	m["session_id"] = run.SessionID
	m["test_id"] = run.TestID
	m["current_test"] = run.CurrentTest
	m["current_step"] = run.CurrentStep
	m["progress_percent"] = run.ProgressPercent
	m["elapsed_ms"] = run.ElapsedMS
	m["local_busy"] = run.LocalBusy
	m["last_error"] = run.LastError
	return m
}

func BuildReadSnapshot(caps CapabilityData, staged StagedParams, run RunSnapshot, keys []string) (map[string]any, *ValidationError) {
	all := BuildAllReadValues(caps, staged, run)
	if len(keys) == 0 {
		return all, nil
	}
	out := make(map[string]any, len(keys))
	for _, k := range keys {
		val, ok := all[k]
		if !ok {
			return nil, &ValidationError{
				Code:    CodeUnknownParam,
				Message: fmt.Sprintf("unknown read key %q", k),
			}
		}
		out[k] = val
	}
	return out, nil
}
