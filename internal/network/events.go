package network

import (
	"bufio"
	"encoding/json"
	"io"
	"strconv"
	"strings"
)

// RunEventKind names one typed event of a streamed or durable turn.
type RunEventKind uint8

const (
	EventNone RunEventKind = iota
	EventRunStarted
	EventAttemptStarted
	EventMessageDelta
	EventReasoningDelta
	EventToolCallStarted
	EventToolCallClient
	EventToolCallCompleted
	EventToolCallInterrupted
	EventToolOutput
	EventToolApprovalRequired
	EventAwaitingInput
	EventRunContinued
	EventRunCompleted
	EventUsageReported
	EventRunFailed
	EventRunCanceled
)

// RunEvent is one typed event. Unused fields are zero for the kind.
type RunEvent struct {
	Kind         RunEventKind
	RunID        string
	JobID        string
	ID           string
	Name         string
	Arguments    map[string]any
	Result       string
	Error        string
	Delta        string
	Stream       string
	Reason       string
	MessageID    string
	Content      string
	Attempt      int
	KindName     string
	Request      map[string]any
	TurnBaseline int
	Usage        *RunUsage
}

// RunEventRecord is one SSE frame with its cursor and typed event.
type RunEventRecord struct {
	ID    int
	Type  string
	Data  map[string]any
	Event *RunEvent
}

// ParseToolArguments reads tool arguments given as an object or a JSON string.
func ParseToolArguments(raw any) map[string]any {
	if m, ok := raw.(map[string]any); ok {
		return m
	}
	if s, ok := raw.(string); ok && strings.TrimSpace(s) != "" {
		var m map[string]any
		if json.Unmarshal([]byte(s), &m) == nil {
			return m
		}
	}
	return map[string]any{}
}

// ParseRunEventRecords reads text/event-stream bytes, calling yield for each
// complete frame.
func ParseRunEventRecords(r io.Reader, yield func(RunEventRecord) error) error {
	scanner := bufio.NewScanner(r)
	scanner.Buffer(make([]byte, 64*1024), 8*1024*1024)
	var (
		eventName string
		eventID   int
		hasID     bool
		dataLines []string
	)
	dispatch := func() error {
		typ := eventName
		id, hid := eventID, hasID
		eventName, eventID, hasID = "", 0, false
		if len(dataLines) == 0 {
			return nil
		}
		payload := strings.Join(dataLines, "\n")
		dataLines = dataLines[:0]
		if typ == "" {
			return nil
		}
		var decoded any
		if err := json.Unmarshal([]byte(payload), &decoded); err != nil {
			return nil
		}
		m, ok := decoded.(map[string]any)
		if !ok {
			return nil
		}
		rec := RunEventRecord{Type: typ, Data: m, Event: parseRunEvent(typ, m)}
		if hid {
			rec.ID = id
		}
		return yield(rec)
	}
	for scanner.Scan() {
		line := scanner.Text()
		if line == "" {
			if err := dispatch(); err != nil {
				return err
			}
			continue
		}
		if strings.HasPrefix(line, ":") {
			continue
		}
		switch {
		case strings.HasPrefix(line, "id:"):
			raw := strings.TrimSpace(strings.TrimPrefix(line, "id:"))
			if n, err := strconv.Atoi(raw); err == nil {
				eventID, hasID = n, true
			}
		case strings.HasPrefix(line, "event:"):
			eventName = strings.TrimSpace(strings.TrimPrefix(line, "event:"))
		case strings.HasPrefix(line, "data:"):
			dataLines = append(dataLines, strings.TrimSpace(strings.TrimPrefix(line, "data:")))
		}
	}
	if err := scanner.Err(); err != nil {
		return err
	}
	return dispatch()
}

func parseRunEvent(typ string, m map[string]any) *RunEvent {
	switch typ {
	case "run.attempt_started":
		attempt := intVal(m["attempt"])
		if attempt == 0 {
			if _, ok := m["attempt"]; !ok {
				return nil
			}
		}
		return &RunEvent{Kind: EventAttemptStarted, Attempt: attempt}
	case "message.delta":
		d := rawStr(m["delta"])
		if d == "" {
			return nil
		}
		return &RunEvent{Kind: EventMessageDelta, Delta: d}
	case "reasoning.delta":
		d := rawStr(m["delta"])
		if d == "" {
			return nil
		}
		return &RunEvent{Kind: EventReasoningDelta, Delta: d}
	case "tool_call.delta":
		name := str(m["name"])
		if name == "" {
			return nil
		}
		return &RunEvent{Kind: EventToolCallStarted, ID: str(m["id"]), Name: name, Arguments: ParseToolArguments(m["arguments"])}
	case "tool_call.client":
		name, id, runID := str(m["name"]), str(m["id"]), str(m["run_id"])
		if name == "" || id == "" || runID == "" {
			return nil
		}
		return &RunEvent{Kind: EventToolCallClient, RunID: runID, JobID: str(m["job_id"]), ID: id, Name: name, Arguments: ParseToolArguments(m["arguments"])}
	case "tool_call.approval_required":
		name, id, runID, jobID := str(m["name"]), str(m["id"]), str(m["run_id"]), str(m["job_id"])
		if name == "" || id == "" || jobID == "" {
			return nil
		}
		return &RunEvent{Kind: EventToolApprovalRequired, RunID: runID, JobID: jobID, ID: id, Name: name, Arguments: ParseToolArguments(m["arguments"]), Reason: str(m["reason"])}
	case "tool_call.output":
		d := rawStr(m["delta"])
		if d == "" {
			return nil
		}
		stream := str(m["stream"])
		if stream == "" {
			stream = "log"
		}
		return &RunEvent{Kind: EventToolOutput, RunID: str(m["run_id"]), JobID: str(m["job_id"]), Stream: stream, Delta: d}
	case "tool_call.completed":
		name := str(m["name"])
		if name == "" || m["result"] == nil {
			return nil
		}
		return &RunEvent{Kind: EventToolCallCompleted, RunID: str(m["run_id"]), JobID: str(m["job_id"]), ID: str(m["id"]), Name: name, Arguments: ParseToolArguments(m["arguments"]), Result: rawStr(m["result"])}
	case "tool_call.interrupted":
		name := str(m["name"])
		if name == "" {
			return nil
		}
		errText := str(m["error"])
		if errText == "" {
			errText = "tool interrupted"
		}
		return &RunEvent{Kind: EventToolCallInterrupted, RunID: str(m["run_id"]), JobID: str(m["job_id"]), ID: str(m["id"]), Name: name, Error: errText}
	case "run.awaiting_input":
		kind := str(m["kind"])
		jobID := str(m["job_id"])
		if kind == "" || (kind != "continue_required" && jobID == "") {
			return nil
		}
		return &RunEvent{Kind: EventAwaitingInput, RunID: str(m["run_id"]), JobID: jobID, KindName: strings.ToLower(kind), Request: mapVal(m["request"])}
	case "run.continued":
		return &RunEvent{Kind: EventRunContinued, RunID: str(m["run_id"]), TurnBaseline: intVal(m["turn_baseline"])}
	case "message.completed":
		content, ok := m["content"].(string)
		if !ok || strings.TrimSpace(content) == "" {
			return nil
		}
		return &RunEvent{Kind: EventRunCompleted, Content: strings.TrimSpace(content), MessageID: str(m["message_id"])}
	case "run.completed":
		usage := ParseRunUsage(m["usage"])
		if usage == nil {
			return nil
		}
		return &RunEvent{Kind: EventUsageReported, Usage: usage, RunID: str(m["run_id"])}
	case "run.failed":
		errText := str(m["error"])
		if errText == "" {
			errText = "Conversation run failed."
		}
		return &RunEvent{Kind: EventRunFailed, Error: errText}
	case "run.canceled":
		return &RunEvent{Kind: EventRunCanceled, RunID: str(m["run_id"])}
	}
	return nil
}

// IsTerminalRunEvent reports whether typ ends a run's event stream.
func IsTerminalRunEvent(typ string) bool {
	return typ == "run.completed" || typ == "run.failed" || typ == "run.canceled"
}
