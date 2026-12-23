package driver

import (
	"bytes"
	_ "embed"
	"encoding/base64"
	"fmt"
	"os"
	"prismServer/database"
	"prismServer/logger"
	"prismServer/utils"
	"strconv"
	"strings"
)

//go:embed instructions/FSW43.csv
var fsw43Instructions string

const (
	fsw43ScreenshotPath = `'C:\R_S\instr\user\temp.png'`
	fsw43TraceCSVPath   = `'C:\R_S\instr\user\VALUES.csv'`
)

type fsw43 struct {
	connection instrument
	commands   map[string]utils.Command
}

var _ saDevice = (*fsw43)(nil)

func (device *fsw43) loadLANDetails(name string) bool {
	d, ok := database.GetDeviceDetails(name)
	if !ok {
		logger.Log.Error("Unable to connect to " + name)
		return false
	}
	device.connection.IPAddress = d.IPAddress
	device.connection.PortNo = int(d.ControlPort)
	device.connection.AlternatePortNo = int(d.AlternateControlPort.Int64)
	device.connection.ReadPortNo = int(d.ReadPort.Int64)
	device.connection.DopplerPortNo = int(d.DopplerPort.Int64)
	device.connection.Timeout = int(d.TimeoutInMillisecs)
	device.connection.Configure(" ", "\n", true, true)
	return true
}

func (device *fsw43) loadCommands() bool {
	inst := readCSV(fsw43Instructions)
	if inst == nil {
		logger.Log.Error("Unable to read FSW43 CSV")
		return false
	}
	device.commands = inst
	return true
}

func (device *fsw43) initializeDevice(name string) {
	device.loadLANDetails(name)
	device.connection.Configure(" ", "\n", true, true)
	device.loadCommands()
}

func (device *fsw43) getCommands(mnemonics []string, arguments []string, replace []string) []utils.Command {
	var cmds = make([]utils.Command, 0, len(mnemonics))
	for i, mnemonic := range mnemonics {
		cmd := device.commands[mnemonic]
		cmd.ArgumentValue = arguments[i]
		cmd.Command = strings.ReplaceAll(cmd.Command, "#", replace[i])
		cmds = append(cmds, cmd)
	}
	return cmds
}

func (device *fsw43) getCommandDatabase() map[string]utils.Command {
	return device.commands
}

func (device *fsw43) communicate(cmds []utils.Command, port string) []string {
	ok := device.connection.Connect(port)
	if !ok {
		logger.Log.Error("Connection timeout")
		return nil
	}
	values, err := device.connection.Communicate(cmds)
	if err != nil {
		logger.Log.Error(err.Error())
		return nil
	}
	return values
}

func (device *fsw43) setSpectrum(centerFrequency float64, span float64, rbw float64, vbw float64) utils.CommandResponse {
	mnemonics := []string{"setCenterFrequency", "setSpan", "setRBW", "setVBW"}
	arguments := []string{
		fmt.Sprintf("%.2f", centerFrequency),
		fmt.Sprintf("%.2f", span),
		fmt.Sprintf("%.2f", rbw),
		fmt.Sprintf("%.2f", vbw),
	}
	cmds := device.getCommands(mnemonics, arguments, make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, cmds[0].Port)
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) setOBWSpectrum(centerFrequency float64, span float64, rbw float64, vbw float64) utils.CommandResponse {
	mnemonics := []string{"setCenterFrequency", "setOBWSpan", "setOBWRBW", "setOBWVBW"}
	arguments := []string{
		fmt.Sprintf("%.2f", centerFrequency),
		fmt.Sprintf("%.2f", span),
		fmt.Sprintf("%.2f", rbw),
		fmt.Sprintf("%.2f", vbw),
	}
	cmds := device.getCommands(mnemonics, arguments, make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) getSpectrum() utils.CommandResponse {
	mnemonics := []string{"getCenterFrequency", "getSpan", "getRBW", "getVBW", "getReferenceLevel"}
	cmds := device.getCommands(mnemonics, make([]string, len(mnemonics)), make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	fValues := utils.GetFloatArray(retVal)
	ret := getSuccessResponse()
	ret.Result["CenterFrequency"] = utils.CommandResult{
		ResultType: "Value",
		Value:      fValues[0],
	}
	ret.Result["Span"] = utils.CommandResult{
		ResultType: "Value",
		Value:      fValues[1],
	}
	ret.Result["RBW"] = utils.CommandResult{
		ResultType: "Value",
		Value:      fValues[2],
	}
	ret.Result["VBW"] = utils.CommandResult{
		ResultType: "Value",
		Value:      fValues[3],
	}
	ret.Result["ReferenceLevel"] = utils.CommandResult{
		ResultType: "Value",
		Value:      fValues[4],
	}
	return ret
}

func (device *fsw43) setMarkerNormal(markerNo int) utils.CommandResponse {
	mnemonics := []string{"setMarkerNormalState"}
	arguments := []string{"ON"}
	replacements := []string{strconv.Itoa(markerNo)}
	cmds := device.getCommands(mnemonics, arguments, replacements)

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) setMarkerDelta(markerNo int) utils.CommandResponse {
	mnemonics := []string{"setMarkerDeltaState"}
	arguments := []string{"ON"}
	replacements := []string{strconv.Itoa(markerNo)}
	cmds := device.getCommands(mnemonics, arguments, replacements)

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) setMarkerMaxPeak(markerNo int) utils.CommandResponse {
	mnemonics := []string{"setMarkerMax"}
	arguments := []string{""}
	replacements := []string{strconv.Itoa(markerNo)}
	cmds := device.getCommands(mnemonics, arguments, replacements)

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) setMarkerMinPeak(markerNo int) utils.CommandResponse {
	mnemonics := []string{"setMarkerMin"}
	arguments := []string{""}
	replacements := []string{strconv.Itoa(markerNo)}
	cmds := device.getCommands(mnemonics, arguments, replacements)

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) getMarkerValue(markerNo int) utils.CommandResponse {
	markerStr := strconv.Itoa(markerNo)
	mnemonics := []string{"getMarkerY", "getMarkerX"}
	replacements := []string{markerStr, markerStr}
	cmds := device.getCommands(mnemonics, make([]string, len(mnemonics)), replacements)

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	fValues := utils.GetFloatArray(retVal)
	ret := getSuccessResponse()
	ret.Result["MarkerY"] = utils.CommandResult{
		ResultType: "Value",
		Value:      fValues[0],
	}
	ret.Result["MarkerX"] = utils.CommandResult{
		ResultType: "Value",
		Value:      fValues[1],
	}
	return ret
}

func (device *fsw43) singleSweep() utils.CommandResponse {
	mnemonics := []string{"setAverageCount", "setSingleSweep"}
	arguments := []string{"1", ""}
	cmds := device.getCommands(mnemonics, arguments, make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) sweepOff() utils.CommandResponse {
	mnemonics := []string{"setSingleSweep"}
	cmds := device.getCommands(mnemonics, make([]string, len(mnemonics)), make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) continuousSweep() utils.CommandResponse {
	mnemonics := []string{"setAverageCount", "setContinuousSweep"}
	arguments := []string{"100", ""}
	cmds := device.getCommands(mnemonics, arguments, make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) restartSweep() utils.CommandResponse {
	mnemonics := []string{"setSweepRestart"}
	cmds := device.getCommands(mnemonics, make([]string, len(mnemonics)), make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) setFrequencyCounterMode(markerNo int) utils.CommandResponse {
	// FSW43 has no counter gate time command; resolution controls counter precision (valid: 0.001..10000 Hz).
	markerStr := strconv.Itoa(markerNo)
	mnemonics := []string{"setMarkerFrequencyCounterMode", "setMarkerFrequencyCounterResolution"}
	arguments := []string{"ON", "1"}
	replacements := []string{markerStr, markerStr}
	cmds := device.getCommands(mnemonics, arguments, replacements)

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) getFrequencyInCounterMode(markerNo int) utils.CommandResponse {
	mnemonics := []string{"getMarkerFrequency"}
	replacements := []string{strconv.Itoa(markerNo)}
	cmds := device.getCommands(mnemonics, make([]string, len(mnemonics)), replacements)

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	fValues := utils.GetFloatArray(retVal)
	ret := getSuccessResponse()
	ret.Result["Frequency"] = utils.CommandResult{
		ResultType: "Value",
		Value:      fValues[0],
	}
	return ret
}

func (device *fsw43) setNormalMode(markerNo int) utils.CommandResponse {
	mnemonics := []string{"setMarkerFrequencyCounterMode", "setTraceMode"}
	arguments := []string{"OFF", "WRIT"}
	replacements := []string{strconv.Itoa(markerNo), ""}
	cmds := device.getCommands(mnemonics, arguments, replacements)

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) setMaxHold() utils.CommandResponse {
	mnemonics := []string{"setTraceMode"}
	arguments := []string{"MAXH"}
	cmds := device.getCommands(mnemonics, arguments, make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) setClearWrite() utils.CommandResponse {
	mnemonics := []string{"setTraceMode"}
	arguments := []string{"WRIT"}
	cmds := device.getCommands(mnemonics, arguments, make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) setMaxHoldOBW() utils.CommandResponse {
	mnemonics := []string{"setTraceModeOBW"}
	arguments := []string{"MAXH"}
	cmds := device.getCommands(mnemonics, arguments, make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) getSweepTime() utils.CommandResponse {
	mnemonics := []string{"getSweepTime"}
	cmds := device.getCommands(mnemonics, make([]string, len(mnemonics)), make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	fValues := utils.GetFloatArray(retVal)
	ret := getSuccessResponse()
	ret.Result["SweepTime"] = utils.CommandResult{
		ResultType: "Value",
		Value:      fValues[0],
	}
	return ret
}

func (device *fsw43) getSweepTimeOBW() utils.CommandResponse {
	mnemonics := []string{"getSweepTimeOBW"}
	cmds := device.getCommands(mnemonics, make([]string, len(mnemonics)), make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	fValues := utils.GetFloatArray(retVal)
	ret := getSuccessResponse()
	ret.Result["SweepTime"] = utils.CommandResult{
		ResultType: "Value",
		Value:      fValues[0],
	}
	return ret
}

func (device *fsw43) setOccupiedBandwidth(bwPercent float64) utils.CommandResponse {
	mnemonics := []string{"setOccupiedBWMode", "setOccupiedBW"}
	arguments := []string{"", fmt.Sprintf("%.1fPCT", bwPercent)}
	cmds := device.getCommands(mnemonics, arguments, make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) getOccupiedBW() utils.CommandResponse {
	// FSW43 CALC:MARK:FUNC:POW:RES? OBW returns only 1 value (occupied bandwidth in Hz).
	mnemonics := []string{"getOccupiedBW"}
	cmds := device.getCommands(mnemonics, make([]string, len(mnemonics)), make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	temp := strings.Split(strings.TrimSpace(retVal[0]), ",")
	fValues := utils.GetFloatArray(temp)
	ret := getSuccessResponse()
	ret.Result["Bandwidth"] = utils.CommandResult{
		ResultType: "Value",
		Value:      fValues[0],
	}
	var power float64
	if len(fValues) > 1 {
		power = fValues[1]
	}
	ret.Result["Power"] = utils.CommandResult{
		ResultType: "Value",
		Value:      power,
	}
	return ret
}

func (device *fsw43) setClearScreen() utils.CommandResponse {
	mnemonics := []string{"setClearScreen"}
	cmds := device.getCommands(mnemonics, make([]string, len(mnemonics)), make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) getOperationStatus() utils.CommandResponse {
	mnemonics := []string{"getOperationWait"}
	cmds := device.getCommands(mnemonics, make([]string, len(mnemonics)), make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) getNoOfRowsToSkipInTrace() utils.CommandResponse {
	// getTraceDump disables exported headers via FORMat:DEXPort:HEADer OFF.
	ret := getSuccessResponse()
	ret.Result["NoOfRows"] = utils.CommandResult{
		ResultType: "Integer",
		Integer:    0,
	}
	return ret
}

func (device *fsw43) setAutoAlignOff() utils.CommandResponse {
	// FSW43 base unit has no native CAL:AUTO OFF command; do not trigger blocking :CAL:ALL here.
	logger.Log.Debug("FSW43 does not support native CAL:AUTO OFF; skipping alignment change")
	return getSuccessResponse()
}

func (device *fsw43) setAutoAlignOn() utils.CommandResponse {
	// Runs an immediate self-alignment (:CAL:ALL), which blocks remote commands until complete.
	mnemonics := []string{"setAutoAlign"}
	cmds := device.getCommands(mnemonics, make([]string, len(mnemonics)), make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) setAllMarkerOff() utils.CommandResponse {
	mnemonics := []string{"setAllMarkerOff", "setAllDeltaMarkerOff"}
	cmds := device.getCommands(mnemonics, make([]string, len(mnemonics)), make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) systemPreset() utils.CommandResponse {
	mnemonics := []string{"setSystemPreset"}
	cmds := device.getCommands(mnemonics, make([]string, len(mnemonics)), make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) setYScale(scale float64) utils.CommandResponse {
	// FSW43 spectrum displays use total Y range (10 divisions) rather than PDIVision.
	rangeDB := scale * 10.0
	if rangeDB < 1 {
		rangeDB = 1
	} else if rangeDB > 200 {
		rangeDB = 200
	}
	mnemonics := []string{"setAmplitudeScale"}
	arguments := []string{fmt.Sprintf("%.2fdB", rangeDB)}
	cmds := device.getCommands(mnemonics, arguments, make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) setPeakThresholdAndExcursion(threshold float64, excursion float64, markerNo int) utils.CommandResponse {
	// FSW43 threshold is global (CALCulate:THReshold); peak excursion is set directly via PEXCursion.
	thStr := strconv.FormatFloat(threshold, 'G', 4, 64)
	exStr := strconv.FormatFloat(excursion, 'G', 4, 64)
	markerNoStr := strconv.Itoa(markerNo)

	mnemonics := []string{"setMarkerPeakThresholdState", "setMarkerPeakThreshold", "setMarkerPeakExcursion"}
	arguments := []string{"1", thStr, exStr}
	replacements := []string{"", "", markerNoStr}
	cmds := device.getCommands(mnemonics, arguments, replacements)

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) nextPeakLeft(markerNo int) utils.CommandResponse {
	mnemonics := []string{"setMarkerLeftPeak"}
	replacements := []string{strconv.Itoa(markerNo)}
	cmds := device.getCommands(mnemonics, make([]string, len(mnemonics)), replacements)

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) nextPeakRight(markerNo int) utils.CommandResponse {
	mnemonics := []string{"setMarkerRightPeak"}
	replacements := []string{strconv.Itoa(markerNo)}
	cmds := device.getCommands(mnemonics, make([]string, len(mnemonics)), replacements)

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) shiftMarker(offset float64, markerNo int) utils.CommandResponse {
	mnemonics := []string{"setMarkerX"}
	arguments := []string{fmt.Sprintf("%.2fHz", offset)}
	replacements := []string{strconv.Itoa(markerNo)}
	cmds := device.getCommands(mnemonics, arguments, replacements)

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) setMarkerNextPeak(markerNo int) utils.CommandResponse {
	mnemonics := []string{"setMarkerNextPeak"}
	arguments := []string{""}
	replacements := []string{strconv.Itoa(markerNo)}
	cmds := device.getCommands(mnemonics, arguments, replacements)

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) setReferenceLevel(level float64) utils.CommandResponse {
	mnemonics := []string{"setReferenceLevel"}
	arguments := []string{fmt.Sprintf("%.2f", level)}
	cmds := device.getCommands(mnemonics, arguments, make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) getPeakFrequencyDeviationFM(firstMarker string, secondMarker string) utils.CommandResponse {
	mnemonics := []string{
		"setMarkerNormalState", "setMarkerMax", "getMarkerX",
		"setMarkerMax", "setMarkerNextPeak", "getMarkerX",
	}
	arguments := []string{"ON", "", "", "", "", ""}
	replacements := []string{firstMarker, firstMarker, firstMarker, secondMarker, secondMarker, secondMarker}
	cmds := device.getCommands(mnemonics, arguments, replacements)

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	fValue := utils.GetFloatArray(retVal)
	ret := getSuccessResponse()
	ret.Result["Frequency1"] = utils.CommandResult{
		ResultType: "Value",
		Value:      fValue[0],
	}
	ret.Result["Frequency2"] = utils.CommandResult{
		ResultType: "Value",
		Value:      fValue[1],
	}
	return ret
}

func (device *fsw43) setPhaseNoiseMode() utils.CommandResponse {
	// Requires R&S FSW-K40 option installed; verifies window layout and initiates sweep.
	mnemonics := []string{"setPhaseNoiseMode", "setPhaseNoiseLogMode", "setDecadeTable"}
	cmds := device.getCommands(mnemonics, make([]string, len(mnemonics)), make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) setSAMode() utils.CommandResponse {
	mnemonics := []string{"setSAMode"}
	cmds := device.getCommands(mnemonics, make([]string, len(mnemonics)), make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) setAutoTune() utils.CommandResponse {
	mnemonics := []string{"setAutoTune"}
	cmds := device.getCommands(mnemonics, make([]string, len(mnemonics)), make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) setMarkerValuePhaseNoise(value float64, markerNo int) utils.CommandResponse {
	markerStr := strconv.Itoa(markerNo)
	mnemonics := []string{"setMarkerPhaseNoise", "setMarkerXPhaseNoise"}
	arguments := []string{"ON", fmt.Sprintf("%.2f", value)}
	replacements := []string{markerStr, markerStr}
	cmds := device.getCommands(mnemonics, arguments, replacements)

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) setPhaseNoiseMeasurement(startOffset float64, stopOffset float64) utils.CommandResponse {
	mnemonics := []string{"setSignalTrackingOff", "setStartOffsetPhaseNoise", "setStopOffsetPhaseNoise"}
	arguments := []string{"0", fmt.Sprintf("%.2f", startOffset), fmt.Sprintf("%.2f", stopOffset)}
	cmds := device.getCommands(mnemonics, arguments, make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	return getSuccessResponse()
}

func (device *fsw43) getPhaseNoiseMarkerY(marker int) utils.CommandResponse {
	mnemonics := []string{"getMarkerYPhaseNoise"}
	replacements := []string{strconv.Itoa(marker)}
	cmds := device.getCommands(mnemonics, make([]string, len(mnemonics)), replacements)

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}
	fValue := utils.GetFloatArray(retVal)
	ret := getSuccessResponse()
	ret.Result["MarkerY"] = utils.CommandResult{
		ResultType: "Value",
		Value:      fValue[0],
	}
	return ret
}

func (device *fsw43) getSpectrumDump() utils.CommandResponse {
	mnemonics := []string{
		"setClearScreen",
		"setFullScreen",
		"setMonochromeBackground",
		"setHardcopyFormat",
		"setScreenDump",
		"setHardcopyExecute",
		"getScreenDump",
	}
	arguments := []string{"", "", "", "PNG", fsw43ScreenshotPath, "", fsw43ScreenshotPath}
	cmds := device.getCommands(mnemonics, arguments, make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}

	data, _ := base64.StdEncoding.DecodeString(retVal[0])
	sep := []byte{0x50, 0x4E, 0x47}
	index := bytes.Index(data, sep)
	if index == -1 {
		return getErrorResponse("Spectrum Dump is Not PNG")
	}
	index = index - 1
	data = data[index:]

	// Tune crop margins on actual FSW43 hardware screenshots if desired.
	crop := utils.CropImage(0, 0, 0, 0, data)
	if crop == nil {
		return getErrorResponse("Unable to Crop Image")
	}

	filename := utils.GetTimeStampedFileName("screenshot")
	filename = utils.Config.BaseFolder + "/screenshots/" + filename + ".png"
	_ = os.WriteFile(filename, crop, os.ModePerm)

	encodedImage := base64.StdEncoding.EncodeToString(crop)
	ret := getSuccessResponse()
	ret.Result["SpectrumDump"] = utils.CommandResult{
		ResultType: "Image",
		String:     encodedImage,
	}
	return ret
}

func (device *fsw43) getTraceDump(points int) utils.CommandResponse {
	mnemonics := []string{
		"setNoOfTracePoints",
		"setExportFormat",
		"setExportSeparator",
		"setExportHeader",
		"setSaveTrace",
		"getScreenDump",
	}
	arguments := []string{
		strconv.Itoa(points),
		"CSV",
		"COMMa",
		"OFF",
		"1, " + fsw43TraceCSVPath,
		fsw43TraceCSVPath,
	}
	cmds := device.getCommands(mnemonics, arguments, make([]string, len(mnemonics)))

	retVal := device.communicate(cmds, "Control")
	if retVal == nil {
		return getErrorResponse("Cannot Communicate with SA")
	}

	data, _ := base64.StdEncoding.DecodeString(retVal[0])
	filename := utils.GetTimeStampedFileName("trace")
	filename = utils.Config.BaseFolder + "/screenshots/" + filename + ".csv"
	_ = os.WriteFile(filename, data, os.ModePerm)

	fileData := string(data)
	ret := getSuccessResponse()
	ret.Result["TraceDump"] = utils.CommandResult{
		ResultType: "String",
		String:     fileData,
	}
	return ret
}
