package main

import (
	"context"
	"log"

	"git.subcult.tv/subculture-collective/clpr/config"
	"git.subcult.tv/subculture-collective/clpr/internal/repository"
	"git.subcult.tv/subculture-collective/clpr/internal/scheduler"
	"git.subcult.tv/subculture-collective/clpr/internal/services"
	"git.subcult.tv/subculture-collective/clpr/pkg/database"
	opensearchpkg "git.subcult.tv/subculture-collective/clpr/pkg/opensearch"
)

// backfill-search rewrites the whole search index from the database once. The
// API does the same at startup and every few hours.
func main() {
	log.Println("Starting search index backfill...")

	cfg, err := config.Load()
	if err != nil {
		log.Fatalf("Failed to load configuration: %v", err)
	}

	db, err := database.NewDB(&cfg.Database)
	if err != nil {
		log.Fatalf("Failed to connect to database: %v", err)
	}
	defer db.Close()

	osClient, err := opensearchpkg.NewClient(&opensearchpkg.Config{
		URL:                cfg.OpenSearch.URL,
		Username:           cfg.OpenSearch.Username,
		Password:           cfg.OpenSearch.Password,
		InsecureSkipVerify: cfg.OpenSearch.InsecureSkipVerify,
	})
	if err != nil {
		log.Fatalf("Failed to initialize OpenSearch client: %v", err)
	}

	ctx := context.Background()
	if err := osClient.Ping(ctx); err != nil {
		log.Fatalf("OpenSearch ping failed: %v", err)
	}
	log.Println("OpenSearch connection established")

	indexer := services.NewSearchIndexerService(osClient)

	log.Println("Initializing search indices...")
	if err := indexer.InitializeIndices(ctx); err != nil {
		log.Fatalf("Failed to initialize indices: %v", err)
	}
	log.Println("Indices initialized successfully")

	sweep := scheduler.NewSearchIndexScheduler(repository.NewClipRepository(db.Pool), indexer, 0, 0)
	if err := sweep.Sweep(ctx); err != nil {
		log.Fatalf("Failed to backfill the search index: %v", err)
	}

	log.Println("Backfill completed successfully!")
}
