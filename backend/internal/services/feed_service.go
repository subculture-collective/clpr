package services

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"git.subcult.tv/subculture-collective/clpr/internal/repository"
	"github.com/google/uuid"
)

var (
	ErrFeedNotFound           = repository.ErrFeedNotFound
	ErrFeedForbidden          = errors.New("feed operation forbidden")
	ErrFeedClipNotFound       = repository.ErrFeedClipNotFound
	ErrFeedMembershipMismatch = repository.ErrFeedMembershipMismatch
)

type FeedService struct {
	feedRepo        *repository.FeedRepository
	clipRepo        *repository.ClipRepository
	userRepo        *repository.UserRepository
	broadcasterRepo *repository.BroadcasterRepository
}

func NewFeedService(
	feedRepo *repository.FeedRepository,
	clipRepo *repository.ClipRepository,
	userRepo *repository.UserRepository,
	broadcasterRepo *repository.BroadcasterRepository,
) *FeedService {
	return &FeedService{
		feedRepo:        feedRepo,
		clipRepo:        clipRepo,
		userRepo:        userRepo,
		broadcasterRepo: broadcasterRepo,
	}
}

// CreateFeed creates a new feed for a user
func (s *FeedService) CreateFeed(ctx context.Context, userID uuid.UUID, req *models.CreateFeedRequest) (*models.Feed, error) {
	feed := &models.Feed{
		ID:            uuid.New(),
		UserID:        userID,
		Name:          req.Name,
		Description:   req.Description,
		Icon:          req.Icon,
		IsPublic:      true,
		FollowerCount: 0,
		CreatedAt:     time.Now(),
		UpdatedAt:     time.Now(),
	}

	if req.IsPublic != nil {
		feed.IsPublic = *req.IsPublic
	}

	err := s.feedRepo.CreateFeed(ctx, feed)
	if err != nil {
		return nil, fmt.Errorf("failed to create feed: %w", err)
	}

	return feed, nil
}

// GetFeed retrieves a feed by ID
func (s *FeedService) GetFeed(ctx context.Context, feedID uuid.UUID, requestingUserID *uuid.UUID) (*models.Feed, error) {
	feed, err := s.feedRepo.GetFeedByID(ctx, feedID)
	if err != nil {
		return nil, err
	}

	// Check if the requesting user has access to this feed
	if !feed.IsPublic {
		if requestingUserID == nil || *requestingUserID != feed.UserID {
			return nil, ErrFeedNotFound
		}
	}

	return feed, nil
}

// GetUserFeeds retrieves all feeds for a user
func (s *FeedService) GetUserFeeds(ctx context.Context, userID uuid.UUID, requestingUserID *uuid.UUID) ([]*models.Feed, error) {
	includePrivate := requestingUserID != nil && *requestingUserID == userID
	return s.feedRepo.GetFeedsByUserID(ctx, userID, includePrivate)
}

// UpdateFeed updates a feed
func (s *FeedService) UpdateFeed(ctx context.Context, feedID, userID uuid.UUID, req *models.UpdateFeedRequest) (*models.Feed, error) {
	feed, err := s.feedRepo.GetFeedByID(ctx, feedID)
	if err != nil {
		return nil, err
	}

	if feed.UserID != userID {
		return nil, ErrFeedForbidden
	}

	if req.Name != nil {
		feed.Name = *req.Name
	}
	if req.Description != nil {
		feed.Description = req.Description
	}
	if req.Icon != nil {
		feed.Icon = req.Icon
	}
	if req.IsPublic != nil {
		feed.IsPublic = *req.IsPublic
	}

	err = s.feedRepo.UpdateFeed(ctx, feed)
	if err != nil {
		return nil, fmt.Errorf("failed to update feed: %w", err)
	}

	return feed, nil
}

// DeleteFeed deletes a feed
func (s *FeedService) DeleteFeed(ctx context.Context, feedID, userID uuid.UUID) error {
	feed, err := s.feedRepo.GetFeedByID(ctx, feedID)
	if err != nil {
		return err
	}

	if feed.UserID != userID {
		return ErrFeedForbidden
	}

	return s.feedRepo.DeleteFeed(ctx, feedID)
}

// AddClipToFeed adds a clip to a feed
func (s *FeedService) AddClipToFeed(ctx context.Context, feedID, userID, clipID uuid.UUID) (*models.FeedItem, error) {
	feed, err := s.feedRepo.GetFeedByID(ctx, feedID)
	if err != nil {
		return nil, err
	}

	if feed.UserID != userID {
		return nil, ErrFeedForbidden
	}

	// Verify clip exists
	clip, err := s.clipRepo.GetByID(ctx, clipID)
	if err != nil {
		return nil, fmt.Errorf("failed to verify clip: %w", err)
	}
	if clip == nil || clip.IsRemoved || clip.IsHidden {
		return nil, ErrFeedClipNotFound
	}

	feedItem := &models.FeedItem{
		ID:      uuid.New(),
		FeedID:  feedID,
		ClipID:  clipID,
		AddedAt: time.Now(),
	}

	err = s.feedRepo.AddClipToFeed(ctx, feedItem)
	if err != nil {
		return nil, fmt.Errorf("failed to add clip to feed: %w", err)
	}

	return feedItem, nil
}

// RemoveClipFromFeed removes a clip from a feed
func (s *FeedService) RemoveClipFromFeed(ctx context.Context, feedID, userID, clipID uuid.UUID) error {
	feed, err := s.feedRepo.GetFeedByID(ctx, feedID)
	if err != nil {
		return err
	}

	if feed.UserID != userID {
		return ErrFeedForbidden
	}

	return s.feedRepo.RemoveClipFromFeed(ctx, feedID, clipID)
}

// GetFeedClips retrieves all clips in a feed
func (s *FeedService) GetFeedClips(ctx context.Context, feedID, expectedOwnerID uuid.UUID, requestingUserID *uuid.UUID) ([]*models.FeedItemWithClip, error) {
	feed, err := s.feedRepo.GetFeedByID(ctx, feedID)
	if err != nil {
		return nil, err
	}
	if feed.UserID != expectedOwnerID {
		return nil, ErrFeedNotFound
	}

	// Check if the requesting user has access to this feed
	if !feed.IsPublic {
		if requestingUserID == nil || *requestingUserID != feed.UserID {
			return nil, ErrFeedNotFound
		}
	}

	return s.feedRepo.GetFeedClips(ctx, feedID)
}

// ReorderFeedClips reorders clips in a feed
func (s *FeedService) ReorderFeedClips(ctx context.Context, feedID, userID uuid.UUID, clipIDs []uuid.UUID) error {
	feed, err := s.feedRepo.GetFeedByID(ctx, feedID)
	if err != nil {
		return err
	}

	if feed.UserID != userID {
		return ErrFeedForbidden
	}

	return s.feedRepo.ReorderFeedClips(ctx, feedID, clipIDs)
}

// FollowFeed adds a follow relationship
func (s *FeedService) FollowFeed(ctx context.Context, userID, expectedOwnerID, feedID uuid.UUID) error {
	feed, err := s.feedRepo.GetFeedByID(ctx, feedID)
	if err != nil {
		return err
	}
	if feed.UserID != expectedOwnerID {
		return ErrFeedNotFound
	}

	if !feed.IsPublic {
		return ErrFeedNotFound
	}

	feedFollow := &models.FeedFollow{
		ID:         uuid.New(),
		UserID:     userID,
		FeedID:     feedID,
		FollowedAt: time.Now(),
	}

	return s.feedRepo.FollowFeed(ctx, feedFollow)
}

// UnfollowFeed removes a follow relationship
func (s *FeedService) UnfollowFeed(ctx context.Context, userID, expectedOwnerID, feedID uuid.UUID) error {
	feed, err := s.feedRepo.GetFeedByID(ctx, feedID)
	if err != nil {
		return err
	}
	if feed.UserID != expectedOwnerID {
		return ErrFeedNotFound
	}
	return s.feedRepo.UnfollowFeed(ctx, userID, feedID)
}

// IsFollowingFeed checks if a user is following a feed
func (s *FeedService) IsFollowingFeed(ctx context.Context, userID, feedID uuid.UUID) (bool, error) {
	return s.feedRepo.IsFollowingFeed(ctx, userID, feedID)
}

// GetFollowedFeeds retrieves all feeds a user is following
func (s *FeedService) GetFollowedFeeds(ctx context.Context, userID uuid.UUID) ([]*models.Feed, error) {
	return s.feedRepo.GetFollowedFeeds(ctx, userID)
}

// DiscoverPublicFeeds retrieves public feeds for discovery
func (s *FeedService) DiscoverPublicFeeds(ctx context.Context, limit, offset int) ([]*models.FeedWithOwner, error) {
	if limit <= 0 || limit > 100 {
		limit = 20
	}
	return s.feedRepo.DiscoverPublicFeeds(ctx, limit, offset)
}

// SearchFeeds searches for public feeds
func (s *FeedService) SearchFeeds(ctx context.Context, query string, limit, offset int) ([]*models.FeedWithOwner, error) {
	if limit <= 0 || limit > 100 {
		limit = 20
	}
	return s.feedRepo.SearchFeeds(ctx, query, limit, offset)
}

func (s *FeedService) GetFollowingFeed(ctx context.Context, userID uuid.UUID, limit, offset int) ([]ClipWithUserData, int, error) {
	// GetFollowingFeed retrieves clips from followed users and broadcasters
	// Validate that the user exists
	_, err := s.userRepo.GetByID(ctx, userID)
	if err != nil {
		return nil, 0, fmt.Errorf("user not found: %w", err)
	}

	// Get clips from followed users and broadcasters
	// This would ideally be a single optimized query
	clips, total, err := s.clipRepo.GetFollowingFeedClips(ctx, userID, limit, offset)
	if err != nil {
		return nil, 0, fmt.Errorf("failed to get following feed clips: %w", err)
	}

	page := make([]models.Clip, len(clips))
	for i, clip := range clips {
		page[i] = clip.Clip
	}
	result := make([]ClipWithUserData, len(clips))
	for i, clip := range WithReactions(ctx, s.clipRepo, page, &userID) {
		result[i] = ClipWithUserData{
			Clip:          clip.Clip,
			UserVote:      clip.UserVote,
			IsFavorited:   clip.IsFavorited,
			UpvoteCount:   clip.UpvoteCount,
			DownvoteCount: clip.DownvoteCount,
			SubmittedBy:   clips[i].SubmittedBy,
		}
	}
	return result, total, nil
}

// GetFilteredClips retrieves clips with comprehensive filtering
func (s *FeedService) GetFilteredClips(ctx context.Context, filters repository.ClipFilters, limit, offset int) ([]models.Clip, int, error) {
	return s.clipRepo.ListWithFilters(ctx, filters, limit, offset)
}

// ClipWithUserContext extends Clip with user-specific fields for feed responses
type ClipWithUserContext struct {
	models.Clip
	UserVote      *int16 `json:"user_vote,omitempty"`
	IsFavorited   bool   `json:"is_favorited"`
	UpvoteCount   int    `json:"upvote_count"`
	DownvoteCount int    `json:"downvote_count"`
}

// MarshalJSON sends the reactions too; the one from Clip would leave them out.
func (c ClipWithUserContext) MarshalJSON() ([]byte, error) {
	return json.Marshal(struct {
		models.ClipWire
		UserVote      *int16 `json:"user_vote,omitempty"`
		IsFavorited   bool   `json:"is_favorited"`
		UpvoteCount   int    `json:"upvote_count"`
		DownvoteCount int    `json:"downvote_count"`
	}{c.Clip.Wire(), c.UserVote, c.IsFavorited, c.UpvoteCount, c.DownvoteCount})
}

// GetFilteredClipsWithUserData retrieves clips with comprehensive filtering and user-specific data
func (s *FeedService) GetFilteredClipsWithUserData(ctx context.Context, filters repository.ClipFilters, limit, offset int, userID *uuid.UUID) ([]ClipWithUserContext, int, error) {
	clips, total, err := s.clipRepo.ListWithFilters(ctx, filters, limit, offset)
	if err != nil {
		return nil, 0, err
	}

	return WithReactions(ctx, s.clipRepo, clips, userID), total, nil
}

// AddReactions fills in the viewer's own vote, save and watch progress on a page of plain clips.
func AddReactions(ctx context.Context, clipRepo *repository.ClipRepository, clips []models.Clip, viewer *uuid.UUID) {
	if viewer == nil {
		return
	}
	reactions, err := clipRepo.ListReactions(ctx, clips, viewer)
	if err != nil {
		// Reactions are optional. Leave them out rather than send wrong ones.
		return
	}
	for i := range clips {
		reaction := reactions[clips[i].ID]
		clips[i].UserVote = reaction.UserVote
		clips[i].IsFavorited = &reaction.IsFavorited
		clips[i].WatchProgress = watchProgress(reaction.Progress, reaction.Finished, clips[i].Duration)
	}
}

// WithReactions adds the vote counts and the viewer's own vote, save and watch progress to a page of clips.
func WithReactions(ctx context.Context, clipRepo *repository.ClipRepository, clips []models.Clip, viewer *uuid.UUID) []ClipWithUserContext {
	// Reactions are optional. Keep the page available if enrichment fails.
	reactions, _ := clipRepo.ListReactions(ctx, clips, viewer)
	enrichedClips := make([]ClipWithUserContext, len(clips))
	for i, clip := range clips {
		reaction := reactions[clip.ID]
		clip.WatchProgress = watchProgress(reaction.Progress, reaction.Finished, clip.Duration)
		enrichedClips[i] = ClipWithUserContext{
			Clip:          clip,
			UpvoteCount:   reaction.Upvotes,
			DownvoteCount: reaction.Downvotes,
			UserVote:      reaction.UserVote,
			IsFavorited:   reaction.IsFavorited,
		}
	}
	return enrichedClips
}
