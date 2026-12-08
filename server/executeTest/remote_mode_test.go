package executeTest

import (
	"context"
	"strings"
	"testing"
	"time"
)

func TestRemoteModeNonInteractivePromptsFailFast(t *testing.T) {
	bgCtx, cancel := context.WithCancel(context.Background())
	defer cancel()

	execCtx := &ExecutionContext{
		InputChannel:  make(chan string),
		UpdateChannel: make(chan interface{}, 10),
		Ui:            &UserInteraction{},
		Progress:      newSingleTestProgress(),
		Ctx:           bgCtx,
		Cancel:        cancel,
		RemoteMode:    true,
	}

	done := make(chan string, 1)
	go func() {
		done <- execCtx.AskForInput("Enter manual value", "0", 0)
	}()

	select {
	case res := <-done:
		if res != "ABORTED" {
			t.Fatalf("expected ABORTED, got %q", res)
		}
	case <-time.After(1 * time.Second):
		t.Fatal("AskForInput blocked in RemoteMode instead of failing fast")
	}

	if execCtx.GetPromptErr() == nil || !strings.Contains(execCtx.GetPromptErr().Error(), "interactive input") {
		t.Fatalf("expected recorded prompt error, got %v", execCtx.GetPromptErr())
	}
	if execCtx.Ctx.Err() == nil {
		t.Fatal("expected execution context to be cancelled on RemoteMode prompt")
	}

	bgCtx2, cancel2 := context.WithCancel(context.Background())
	defer cancel2()
	execCtx2 := &ExecutionContext{
		InputChannel:  make(chan string),
		UpdateChannel: make(chan interface{}, 10),
		Ui:            &UserInteraction{},
		Progress:      newSingleTestProgress(),
		Ctx:           bgCtx2,
		Cancel:        cancel2,
		RemoteMode:    true,
	}
	if ok := execCtx2.AskForConfirmation("Continue?", 10); ok {
		t.Fatal("AskForConfirmation must return false in RemoteMode")
	}
	if execCtx2.GetPromptErr() == nil || !strings.Contains(execCtx2.GetPromptErr().Error(), "interactive confirmation") {
		t.Fatalf("expected confirmation prompt error, got %v", execCtx2.GetPromptErr())
	}
}
