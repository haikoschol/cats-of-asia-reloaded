package main

import (
	"database/sql"
	"log"
	"net/http"

	"golang.org/x/crypto/bcrypt"
)

func (app *application) home(w http.ResponseWriter, r *http.Request) {
	data, err := app.pageData(r)
	if err != nil {
		log.Printf("page data error: %v", err)
		http.Error(w, "Internal Server Error", http.StatusInternalServerError)
		return
	}

	if err := app.config.validateMap(); err != nil {
		data.MapError = "Map unavailable: set MAPBOX_ACCESS_TOKEN to a public Mapbox token (pk.) in .env and restart the app."
	} else {
		data.MapboxAccessToken = app.config.MapboxAccessToken
	}

	app.renderPage(w, http.StatusOK, "home.tmpl", data)
}

func (app *application) favorites(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		w.Header().Set("Allow", "GET, HEAD")
		http.Error(w, "Method Not Allowed", http.StatusMethodNotAllowed)
		return
	}
	data, err := app.pageData(r)
	if err != nil {
		log.Printf("page data error: %v", err)
		http.Error(w, "Internal Server Error", http.StatusInternalServerError)
		return
	}
	data.FavoritesPage = true
	app.renderPage(w, http.StatusOK, "favorites.tmpl", data)
}

func (app *application) nearMe(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		w.Header().Set("Allow", "GET, HEAD")
		http.Error(w, "Method Not Allowed", http.StatusMethodNotAllowed)
		return
	}
	data, err := app.pageData(r)
	if err != nil {
		log.Printf("page data error: %v", err)
		http.Error(w, "Internal Server Error", http.StatusInternalServerError)
		return
	}
	data.NearMePage = true
	app.renderPage(w, http.StatusOK, "nearme.tmpl", data)
}

func (app *application) logout(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		w.Header().Set("Allow", http.MethodPost)
		http.Error(w, "Method Not Allowed", http.StatusMethodNotAllowed)
		return
	}

	if err := app.sessionManager.Destroy(r.Context()); err != nil {
		log.Printf("session destruction error: %v", err)
		http.Error(w, "Internal Server Error", http.StatusInternalServerError)
		return
	}

	http.Redirect(w, r, "/", http.StatusSeeOther)
}

func (app *application) login(w http.ResponseWriter, r *http.Request) {
	userID, err := app.authenticatedUserID(r.Context())
	if err != nil {
		log.Printf("authentication check error: %v", err)
		http.Error(w, "Internal Server Error", http.StatusInternalServerError)
		return
	}
	if userID != 0 {
		http.Redirect(w, r, "/", http.StatusSeeOther)
		return
	}

	switch r.Method {
	case http.MethodGet:
		app.renderLogin(w, r, http.StatusOK, templateData{})
	case http.MethodPost:
		if err := r.ParseForm(); err != nil {
			http.Error(w, "Bad Request", http.StatusBadRequest)
			return
		}

		username := r.PostForm.Get("username")
		password := r.PostForm.Get("password")

		if username == "" || password == "" {
			app.renderLogin(w, r, http.StatusUnprocessableEntity, templateData{
				Username:  username,
				FormError: "Username and password are required.",
			})
			return
		}

		var userID int
		var hashedPassword string
		err := app.usersDB.QueryRow(
			"SELECT id, hashed_password FROM users WHERE username = $1",
			username,
		).Scan(&userID, &hashedPassword)
		if err == sql.ErrNoRows {
			app.renderLogin(w, r, http.StatusUnauthorized, templateData{
				Username:  username,
				FormError: "Username or password is incorrect.",
			})
			return
		}
		if err != nil {
			log.Printf("database query error: %v", err)
			http.Error(w, "Internal Server Error", http.StatusInternalServerError)
			return
		}

		if bcrypt.CompareHashAndPassword([]byte(hashedPassword), []byte(password)) != nil {
			app.renderLogin(w, r, http.StatusUnauthorized, templateData{
				Username:  username,
				FormError: "Username or password is incorrect.",
			})
			return
		}

		if err := app.sessionManager.RenewToken(r.Context()); err != nil {
			log.Printf("session renewal error: %v", err)
			http.Error(w, "Internal Server Error", http.StatusInternalServerError)
			return
		}
		app.sessionManager.Put(r.Context(), "authenticatedUserID", userID)
		app.sessionManager.Remove(r.Context(), "csrfToken")

		http.Redirect(w, r, "/", http.StatusSeeOther)
	default:
		w.Header().Set("Allow", "GET, POST")
		http.Error(w, "Method Not Allowed", http.StatusMethodNotAllowed)
	}
}

func (app *application) version(w http.ResponseWriter, r *http.Request) {
	http.ServeFileFS(w, r, staticFiles, "static/version.txt")
}

func (app *application) routes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/", app.home)
	mux.HandleFunc("/favorites", app.favorites)
	mux.HandleFunc("/nearme", app.nearMe)
	mux.HandleFunc("/upload", app.requireLogin(app.upload))
	mux.HandleFunc("/login", app.login)
	mux.HandleFunc("/logout", app.requireLogin(app.logout))
	mux.HandleFunc("/api/photos", app.photos)
	mux.HandleFunc("/api/photos/exists", app.requireLoginJSON(app.photoExists))
	mux.HandleFunc("/api/photos/upload-url", app.requireLoginJSON(app.createPhotoUploadURL))
	mux.HandleFunc("/api/photos/save", app.requireLoginJSON(app.saveUploadedPhoto))
	mux.HandleFunc("/api/photos/nearby", app.nearbyPhotos)
	mux.HandleFunc("/api/locations/reverse", app.requireLoginJSON(app.reverseGeocode))
	// Public embedded assets need no session lookup. A session-store failure
	// must not turn JavaScript/CSS requests into plain-text error responses.
	root := http.NewServeMux()
	root.HandleFunc("/version", app.version)
	root.Handle("/static/", http.FileServerFS(staticFiles))
	root.Handle("/", app.sessionManager.LoadAndSave(app.protectCSRF(mux)))
	return root
}
