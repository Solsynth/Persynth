package network

import (
	"context"
	"errors"
	"fmt"
	"io"
	"mime/multipart"
	"net/http"
	"net/textproto"
	"os"
	"path/filepath"
	"strings"
)

// UploadProgress reports bytes handed to the transport and the body length.
type UploadProgress func(sent, total int64)

// UploadAttachment uploads a local file to Solar Network drive and returns its
// id. onProgress is called as the body is consumed; cancelling ctx aborts the
// upload mid-flight.
func (c *Client) UploadAttachment(ctx context.Context, filePath, contentType string, onProgress UploadProgress) (string, error) {
	f, err := os.Open(filePath)
	if err != nil {
		return "", err
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil {
		return "", err
	}
	pr, pw := io.Pipe()
	writer := multipart.NewWriter(pw)
	go func() {
		part, err := createFormFile(writer, "file", filepath.Base(filePath), contentType)
		if err != nil {
			pw.CloseWithError(err)
			return
		}
		// Consume in chunks so progress reflects what actually left the app.
		buf := make([]byte, 32*1024)
		var sent int64
		total := info.Size()
		for {
			if err := ctx.Err(); err != nil {
				pw.CloseWithError(err)
				return
			}
			n, rerr := f.Read(buf)
			if n > 0 {
				if _, werr := part.Write(buf[:n]); werr != nil {
					pw.CloseWithError(werr)
					return
				}
				sent += int64(n)
				if onProgress != nil {
					onProgress(sent, total)
				}
			}
			if rerr == io.EOF {
				break
			}
			if rerr != nil {
				pw.CloseWithError(rerr)
				return
			}
		}
		if err := writer.Close(); err != nil {
			pw.CloseWithError(err)
			return
		}
		pw.Close()
	}()

	req, err := newDriveRequest(ctx, c, "POST", "/files/upload/direct", pr)
	if err != nil {
		pw.Close()
		return "", err
	}
	req.Header.Set("Content-Type", writer.FormDataContentType())
	resp, err := c.httpClient().Do(req)
	if err != nil {
		pw.CloseWithError(err)
		return "", err
	}
	defer resp.Body.Close()
	data, _ := io.ReadAll(resp.Body)
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return "", apiErrorFrom(resp.StatusCode, data)
	}
	m, err := parseJSONMap(data)
	if err != nil || m == nil {
		return "", errors.New("invalid file-upload response")
	}
	id := str(m["id"])
	if id == "" {
		return "", errors.New("invalid file-upload response")
	}
	return id, nil
}

func newDriveRequest(ctx context.Context, c *Client, method, path string, body io.Reader) (*http.Request, error) {
	req, err := httpNewRequestWithContext(ctx, method, strings.TrimRight(c.DriveBaseURL(), "/")+path, body)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Accept", "application/json")
	if c.UserAgent != "" {
		req.Header.Set("User-Agent", c.UserAgent)
	}
	if c.Auth != nil {
		if tok, terr := c.Auth.AccessToken(ctx); terr == nil && strings.TrimSpace(tok) != "" {
			req.Header.Set("Authorization", "Bearer "+strings.TrimSpace(tok))
		}
	}
	return req, nil
}

// createFormFile builds a multipart file part with an optional content type.
func createFormFile(w *multipart.Writer, field, filename, contentType string) (io.Writer, error) {
	h := make(textproto.MIMEHeader)
	h.Set("Content-Disposition", fmt.Sprintf(`form-data; name="%s"; filename="%s"`, escapeQuotes(field), escapeQuotes(filename)))
	if contentType == "" {
		contentType = "application/octet-stream"
	}
	h.Set("Content-Type", contentType)
	return w.CreatePart(h)
}

func escapeQuotes(s string) string {
	return strings.ReplaceAll(strings.ReplaceAll(s, `\`, `\\`), `"`, `\"`)
}

var httpNewRequestWithContext = http.NewRequestWithContext
