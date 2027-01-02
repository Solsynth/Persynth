package ui

import (
	"fmt"
	"time"

	"snya/internal/network"
)

// Sentinels for tool results that never came from the stream.
const (
	toolResultInterrupted = "interrupted"
	toolResultEarlierTurn = "earlier turn"
	toolResultUnknownTool = "unknown tool"
)

type bubbleKind int

const (
	bubbleUser bubbleKind = iota
	bubbleAssistant
	bubbleThinking
	bubbleTool
)

type attachmentUpload int

const (
	uploadReady attachmentUpload = iota
	uploadUploading
	uploadFailed
)

// pickedImage is one local image chosen for the next message.
type pickedImage struct {
	Name        string
	Path        string
	ByteSize    int64
	ContentType string
}

// chatAttachment is one file riding with a user turn: an image uploaded to
// the drive, a drive file linked by id, or a block of pasted text.
type chatAttachment struct {
	ID          int
	FileID      string
	Text        string
	Name        string
	IsText      bool
	LocalPath   string
	ByteSize    int64
	ContentType string
	Upload      attachmentUpload
	Progress    float64
	HasProgress bool
	Err         string
}

func (a *chatAttachment) IsUploading() bool { return a.Upload == uploadUploading }
func (a *chatAttachment) HasFailed() bool   { return a.Upload == uploadFailed }
func (a *chatAttachment) IsSendable() bool {
	return a.IsText || (a.Upload == uploadReady && a.FileID != "")
}
func (a *chatAttachment) CharacterCount() int { return len(a.Text) }

func (a *chatAttachment) InputPart() network.RunInputPart {
	if a.IsText {
		return network.TextPart(a.Text, a.Name)
	}
	return network.ImagePart(a.FileID)
}

func (a *chatAttachment) Clone() *chatAttachment {
	cp := *a
	return &cp
}

// chatBubble is one row of the conversation log.
type chatBubble struct {
	Kind        bubbleKind
	Text        string
	Streaming   bool
	Collapsed   bool
	Touched     bool
	Attachments []*chatAttachment
	TurnID      int
	ToolCallID  *string
	ToolArgs    map[string]any
	ToolResult  string
	ToolRunning bool
	Usage       *network.RunUsage
	RunID       string
	MessageID   string
	Time        *time.Time
}

func (b *chatBubble) Clone() *chatBubble {
	cp := *b
	if b.Attachments != nil {
		cp.Attachments = append([]*chatAttachment(nil), b.Attachments...)
	}
	return &cp
}

type pendingQuestion struct {
	RunID     string
	JobID     string
	Questions []network.AskUserQuestion
}

type pendingApproval struct {
	RunID      string
	JobID      string
	ToolCallID string
	Name       string
	Args       map[string]any
	Reason     string
}

type pendingContinue struct {
	RunID              string
	Reason             string
	Message            string
	TurnsUsed          int
	MaxTurns           int
	ElapsedSeconds     int
	MaxDurationSeconds int
}

// chatState is the Insight page's state.
type chatState struct {
	Bubbles             []*chatBubble
	Pending             []*chatAttachment
	ConversationID      string
	AgentID             string
	Busy                bool
	LoadingConversation bool
	Err                 string
	Unauthorized        bool
	Usage               *network.ConversationUsage
	PendingQuestion     *pendingQuestion
	PendingApproval     *pendingApproval
	PendingContinue     *pendingContinue
	// ThreadSeq increments whenever the open thread changes, including a
	// new chat, so the UI plays its opening transition once per navigation.
	ThreadSeq int
}

func (s *chatState) Clone() *chatState {
	cp := *s
	cp.Bubbles = append([]*chatBubble(nil), s.Bubbles...)
	cp.Pending = append([]*chatAttachment(nil), s.Pending...)
	return &cp
}

func (s *chatState) AttachmentsUploading() bool {
	for _, a := range s.Pending {
		if a.IsUploading() {
			return true
		}
	}
	return false
}

func (s *chatState) AttachmentsFailed() bool {
	for _, a := range s.Pending {
		if a.HasFailed() {
			return true
		}
	}
	return false
}

func (s *chatState) HasSendableAttachments() bool {
	for _, a := range s.Pending {
		if a.IsSendable() {
			return true
		}
	}
	return false
}

func (s *chatState) UploadingCount() int {
	n := 0
	for _, a := range s.Pending {
		if a.IsUploading() {
			n++
		}
	}
	return n
}

// bubblesFromMessage replays one persisted message into rows.
func bubblesFromMessage(msg network.Message) []*chatBubble {
	switch msg.Role {
	case "assistant":
		var out []*chatBubble
		if msg.ReasoningContent != "" {
			out = append(out, &chatBubble{Kind: bubbleThinking, Text: msg.ReasoningContent, Collapsed: true})
		}
		for _, call := range msg.ToolCalls {
			args := network.ParseToolArguments(call.Arguments)
			id := call.ID
			out = append(out, &chatBubble{
				Kind: bubbleTool, Text: call.Name, ToolCallID: &id, ToolArgs: args,
				ToolResult: toolResultEarlierTurn, Collapsed: true,
			})
		}
		if content := trimSpace(msg.Content); content != "" {
			out = append(out, &chatBubble{
				Kind: bubbleAssistant, Text: content, RunID: msg.RunID, MessageID: msg.ID,
				Usage: msg.Usage, Time: msg.CreatedAt,
			})
		}
		return out
	case "user":
		content := trimSpace(msg.Content)
		atts := attachmentsFromMessage(msg)
		if content == "" && len(atts) == 0 {
			return nil
		}
		return []*chatBubble{{Kind: bubbleUser, Text: content, MessageID: msg.ID, Attachments: atts, Time: msg.CreatedAt}}
	default:
		return nil
	}
}

func attachmentsFromMessage(msg network.Message) []*chatAttachment {
	if len(msg.InputParts) == 0 {
		var out []*chatAttachment
		for _, id := range msg.AttachmentIDs {
			out = append(out, &chatAttachment{FileID: id})
		}
		return out
	}
	var out []*chatAttachment
	for _, p := range msg.InputParts {
		if p.Type == "text" {
			out = append(out, &chatAttachment{Text: p.Text, Name: p.Name, IsText: true})
		} else if p.AttachmentID != "" {
			out = append(out, &chatAttachment{FileID: p.AttachmentID})
		}
	}
	return out
}

func pastedTextFileName(now time.Time) string {
	two := func(v int) string {
		if v < 10 {
			return "0" + itoa(v)
		}
		return itoa(v)
	}
	return fmt.Sprintf("Pasted text %d-%s-%s %s%s%s.txt", now.Year(), two(int(now.Month())), two(now.Day()), two(now.Hour()), two(now.Minute()), two(now.Second()))
}
