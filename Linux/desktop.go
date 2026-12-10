// The desktop bridge keeps credentials on loopback and forwards only MedCore API routes.
package main

import (
	"bytes"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

var routes = map[string]string{
	"auth/email/password": "POST", "auth/email/code/request": "POST", "auth/email/code": "POST",
	"auth/email/password/reset/request": "POST", "auth/email/password/reset": "POST", "auth/logout": "POST",
	"auth/google/start": "POST", "auth/google/complete": "POST", "auth/apple": "POST", "auth/methods": "GET",
	"auth/device": "POST", "private-sync/capabilities": "GET", "private-sync/pull": "POST", "private-sync/push": "POST",
}

func randomKey() string {
	var raw [32]byte
	if _, err := rand.Read(raw[:]); err != nil {
		log.Fatal(err)
	}
	return hex.EncodeToString(raw[:])
}
func instanceKey() string {
	dir, err := os.UserConfigDir()
	if err != nil {
		log.Fatal(err)
	}
	dir = filepath.Join(dir, "medcore-linux")
	if err = os.MkdirAll(dir, 0700); err != nil {
		log.Fatal(err)
	}
	path := filepath.Join(dir, "launcher.key")
	key := randomKey()
	f, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err == nil {
		_, err = f.WriteString(key)
		if err != nil {
			log.Fatal(err)
		}
		if err = f.Close(); err != nil {
			log.Fatal(err)
		}
		return key
	}
	if !errors.Is(err, os.ErrExist) {
		log.Fatal(err)
	}
	raw, err := os.ReadFile(path)
	if err != nil || len(raw) != 64 {
		log.Fatal("无法读取启动凭据")
	}
	return string(raw)
}
func proof(key, challenge string) string {
	m := hmac.New(sha256.New, []byte(key))
	m.Write([]byte(challenge))
	return hex.EncodeToString(m.Sum(nil))
}
func main() {
	serve := flag.Bool("serve", false, "在终端运行本机学习服务")
	endpoint := flag.String("endpoint", "https://api.getmedcore.com", "MedCore HTTPS 服务")
	port := flag.Int("port", 18726, "本机端口")
	flag.Parse()
	base, err := url.Parse(*endpoint)
	if err != nil || base.Scheme != "https" || base.Host == "" || base.User != nil || base.RawQuery != "" || base.Fragment != "" {
		log.Fatal("需要有效的 HTTPS 服务地址")
	}
	addr := fmt.Sprintf("127.0.0.1:%d", *port)
	origin := "http://" + addr
	client := http.Client{Timeout: 35 * time.Second, CheckRedirect: func(req *http.Request, via []*http.Request) error { return http.ErrUseLastResponse }}
	openURL := origin
	if flag.NArg() > 0 {
		u, e := url.Parse(flag.Arg(0))
		if e != nil || u.Scheme != "medcore" || u.Host != "apple-login" || u.Path != "" || len(u.RawQuery) > 8192 || u.Fragment != "" {
			log.Fatal("无效的 Apple 回调")
		}
		openURL = origin + "/#apple?" + u.RawQuery
	}
	key := instanceKey()
	ln, err := net.Listen("tcp", addr)
	if err != nil {
		if *serve {
			log.Fatal(err)
		}
		challenge := randomKey()
		r, e := client.Get(origin + "/instance/" + challenge)
		if e != nil {
			log.Fatal(err)
		}
		defer r.Body.Close()
		data, _ := io.ReadAll(io.LimitReader(r.Body, 128))
		if string(data) != proof(key, challenge) {
			log.Fatal("端口已被其他程序使用")
		}
		if e = exec.Command("xdg-open", openURL).Run(); e != nil {
			log.Fatal(e)
		}
		return
	}
	exe, err := os.Executable()
	if err != nil {
		log.Fatal(err)
	}
	dir := filepath.Dir(exe)
	handler := func(w http.ResponseWriter, r *http.Request) {
		if r.Host != addr {
			http.Error(w, "host", 403)
			return
		}
		w.Header().Set("Referrer-Policy", "no-referrer")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Content-Security-Policy", "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; worker-src 'self' blob:; img-src 'self' data: blob:; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'")
		path := r.URL.Path
		if path == "/configuration" {
			w.Header().Set("Content-Type", "application/json")
			json.NewEncoder(w).Encode(map[string]string{"endpoint": base.String()})
			return
		}
		if challenge, ok := strings.CutPrefix(path, "/instance/"); ok && len(challenge) == 64 {
			fmt.Fprint(w, proof(key, challenge))
			return
		}
		name, apiRoute := strings.CutPrefix(path, "/api/")
		if apiRoute || path == "/ai/deepseek" {
			method, ok := routes[name]
			target := strings.TrimSuffix(base.String(), "/") + "/v1/" + name
			if path == "/ai/deepseek" {
				target = "https://api.deepseek.com/chat/completions"
				method, ok = "POST", true
			}
			if !ok || r.Method != "POST" || r.Header.Get("Origin") != origin || r.Header.Get("Content-Type") != "application/json" {
				http.Error(w, "request", 403)
				return
			}
			data, e := io.ReadAll(http.MaxBytesReader(w, r.Body, 4000000))
			if e != nil {
				http.Error(w, "size", 413)
				return
			}
			var body io.Reader
			if method == "POST" {
				body = bytes.NewReader(data)
			}
			req, e := http.NewRequestWithContext(r.Context(), method, target, body)
			if e != nil {
				http.Error(w, "request", 400)
				return
			}
			req.Header.Set("Content-Type", "application/json")
			req.Header.Set("Authorization", r.Header.Get("Authorization"))
			resp, e := client.Do(req)
			if e != nil {
				http.Error(w, "账号服务连接失败", 502)
				return
			}
			defer resp.Body.Close()
			data, e = io.ReadAll(io.LimitReader(resp.Body, 12000001))
			if e != nil || len(data) > 12000000 {
				http.Error(w, "response size", 502)
				return
			}
			w.Header().Set("Content-Type", "application/json")
			if resp.StatusCode >= 300 && resp.StatusCode < 400 {
				http.Error(w, "unexpected redirect", 502)
				return
			}
			w.WriteHeader(resp.StatusCode)
			w.Write(data)
			return
		}
		if r.Method != "GET" && r.Method != "HEAD" {
			http.Error(w, "method", 405)
			return
		}
		if strings.HasPrefix(path, "/vendor/") && filepath.IsLocal(path[1:]) {
			if strings.HasSuffix(path, ".mjs") {
				w.Header().Set("Content-Type", "text/javascript")
			}
			http.ServeFile(w, r, filepath.Join(dir, path[1:]))
			return
		}
		if strings.HasPrefix(path, "/media/") && filepath.IsLocal(strings.TrimPrefix(path, "/")) {
			if strings.HasSuffix(path, ".txt") {
				w.Header().Set("Content-Type", "text/plain; charset=utf-8")
			}
			http.ServeFile(w, r, filepath.Join(dir, path[1:]))
			return
		}
		switch path {
		case "/":
			path = "/index.html"
		case "/index.html", "/app.js", "/catalog.js", "/cloud.js", "/study.js", "/exam.js", "/classroom.js", "/backup.js", "/ai.js", "/documents.js", "/word-import.js", "/native-backup.js", "/style.css", "/icon.png":
		default:
			http.NotFound(w, r)
			return
		}
		http.ServeFile(w, r, filepath.Join(dir, path[1:]))
	}
	fmt.Println(origin)
	if !*serve {
		go func() {
			if e := exec.Command("xdg-open", openURL).Run(); e != nil {
				log.Print(e)
			}
		}()
	}
	srv := &http.Server{Handler: http.HandlerFunc(handler), ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 40 * time.Second, WriteTimeout: 45 * time.Second, IdleTimeout: 60 * time.Second}
	log.Fatal(srv.Serve(ln))
}
