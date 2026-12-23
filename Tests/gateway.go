package main

import (
	"encoding/json"
	"fmt"
	"github.com/coder/websocket"
	"net/http"
)

type M = map[string]any

func main() {
	http.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("CF-Access-Client-Id") != "fixture-id" || r.Header.Get("CF-Access-Client-Secret") != "fixture-secret" || r.Header.Get("Sec-WebSocket-Protocol") != "ollupi.token, fixture-token" {
			fmt.Println("bad headers")
			http.Error(w, "auth", 403)
			return
		}
		c, e := websocket.Accept(w, r, &websocket.AcceptOptions{Subprotocols: []string{"ollupi.token"}})
		if e != nil {
			return
		}
		defer c.CloseNow()
		ctx := r.Context()
		date := "2026-12-13T00:00:00.123456789Z"
		settings := M{"permissions": M{}}
		t := M{"id": "t", "title": "Test", "createdAt": date, "updatedAt": date, "status": "idle", "settings": settings, "workspaceId": "w"}
		hubRows := []M{}
		for {
			k, b, e := c.Read(ctx)
			if e != nil {
				return
			}
			if k != websocket.MessageText {
				panic("binary")
			}
			var m M
			json.Unmarshal(b, &m)
			if m["method"] == nil {
				if m["result"] == nil {
					return
				}
				continue
			}
			fmt.Println(m["method"])
			var v any
			switch m["method"] {
			case "initialize":
				v = M{"serverInfo": M{"name": "fixture", "version": "1"}, "protocolSha256": "test"}
			case "initialized":
				continue
			case "workspace/startHub":
				v = M{"workspace": M{"id": "hub", "name": "Super Agent", "kind": "hub", "environmentId": "e", "providers": M{}, "rootPath": "/", "settings": settings, "createdAt": date, "updatedAt": date}}
			case "workspace/list":
				v = M{"seq": 1, "data": []M{{"id": "w", "name": "Work", "kind": "project", "environmentId": "e", "providers": M{}, "rootPath": "/", "settings": settings, "createdAt": date, "updatedAt": date}}}
			case "model/list":
				v = M{"seq": 1, "default": "main/test", "data": []M{{"name": "test", "connection": "main/test"}, {"name": "review", "connection": "main/review"}}}
			case "thread/list":
				params, _ := m["params"].(M)
				if params["workspaceId"] == "hub" {
					if params["limit"] != float64(1) {
						return
					}
					v = M{"seq": 1, "hasMore": false, "data": hubRows}
				} else {
					v = M{"seq": 1, "hasMore": false, "data": []M{t}}
				}
			case "thread/start":
				params, _ := m["params"].(M)
				if params["workspaceId"] == "hub" {
					first, _ := params["firstMessage"].(M)
					parts, _ := first["input"].([]any)
					if len(parts) != 1 || first["threadId"] == nil {
						return
					}
					row := M{}
					for key, val := range t {
						row[key] = val
					}
					row["id"] = first["threadId"]
					row["workspaceId"] = "hub"
					if len(hubRows) == 0 {
						hubRows = append(hubRows, row)
					}
					v = M{"thread": hubRows[0]}
					break
				}
				v = M{"thread": t}
			case "thread/resume":
				v = M{"seq": 1, "hasMore": false, "items": []M{}, "turns": []M{}, "thread": t}
			case "thread/read":
				// Another device answers the question while this client reads history.
				item := M{"id": "q", "turnId": "r", "seq": 3, "updated": 4, "startedAt": date, "type": "toolCall", "status": "inProgress", "input": M{"askedAt": date, "answered": true, "request": M{}}}
				b, _ = json.Marshal(M{"jsonrpc": "2.0", "method": "item/changed", "params": M{"threadId": "t", "seq": 4, "item": item}})
				c.Write(ctx, k, b)
				v = M{"seq": 4, "hasMore": false, "items": []M{item}, "turns": []M{}, "thread": t}
			case "turn/interrupt":
				params, _ := m["params"].(M)
				if params["threadId"] != "t" || params["turnId"] != "r" {
					return
				}
				turn := M{"agent": "full-main-agent", "id": "r", "model": M{"name": "test", "connection": "main/test"}, "queuedAt": date, "responses": []M{}, "status": "interrupted", "threadId": "t", "usage": M{"cacheWriteInputTokens": 0, "cachedInputTokens": 0, "inputTokens": 1, "outputTokens": 0}}
				b, _ = json.Marshal(M{"jsonrpc": "2.0", "method": "turn/changed", "params": M{"threadId": "t", "seq": 5, "turn": turn}})
				c.Write(ctx, k, b)
				v = M{}
			case "turn/start":
				params, _ := m["params"].(M)
				connection, _ := params["connection"].(string)
				if connection == "" {
					connection = "main/test"
				}
				name := "test"
				if connection == "main/review" {
					name = "review"
				}
				v = M{"turn": M{"agent": "full-main-agent", "id": "r", "model": M{"name": name, "connection": connection}, "queuedAt": date, "responses": []M{}, "status": "inProgress", "threadId": "t", "usage": M{"cacheWriteInputTokens": 0, "cachedInputTokens": 0, "inputTokens": 1, "outputTokens": 0}}}
			default:
				return
			}
			b, _ = json.Marshal(M{"jsonrpc": "2.0", "id": m["id"], "result": v})
			c.Write(ctx, k, b)
			if m["method"] == "model/list" {
				t["nextConnection"] = "main/review"
				b, _ = json.Marshal(M{"jsonrpc": "2.0", "method": "thread/changed", "params": M{"threadId": "t", "seq": 2, "thread": t}})
				c.Write(ctx, k, b)
			}
			if m["method"] == "thread/resume" {
				for i, req := range []M{
					{"method": "item/toolCall/requestApproval", "params": M{"threadId": "t", "turnId": "r", "itemId": "a", "tool": "test", "server": "test", "arguments": M{}, "approvalId": "approve", "availableDecisions": []string{"decline"}}},
					{"method": "item/tool/requestUserInput", "params": M{"threadId": "t", "turnId": "r", "itemId": "q", "questions": []M{{"header": "test", "id": "q1", "question": "test?"}}}},
				} {
					req["jsonrpc"] = "2.0"
					req["id"] = i + 101
					b, _ = json.Marshal(req)
					c.Write(ctx, k, b)
				}
			}
			if m["method"] == "turn/start" {
				b, _ = json.Marshal(M{"jsonrpc": "2.0", "method": "item/delta", "params": M{"threadId": "t", "turnId": "r", "itemId": "i", "type": "agentMessage", "delta": "你好", "offset": 0}})
				c.Write(ctx, k, b)
			}
		}
	})
	panic(http.ListenAndServe("127.0.0.1:49381", nil))
}
