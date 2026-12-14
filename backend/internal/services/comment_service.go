package services

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"strings"
	"time"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"git.subcult.tv/subculture-collective/clpr/internal/repository"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/microcosm-cc/bluemonday"
	"github.com/yuin/goldmark"
	"github.com/yuin/goldmark/extension"
	"github.com/yuin/goldmark/parser"
	"github.com/yuin/goldmark/renderer/html"
)

const (
	// MaxCommentLength is the maximum allowed comment length
	MaxCommentLength = 10000
	// MinCommentLength is the minimum allowed comment length
	MinCommentLength = 1
	// MaxNestingDepth is the maximum nesting depth for replies
	MaxNestingDepth = 10
	// EditWindowMinutes is how long a user can edit their comment
	EditWindowMinutes = 15
	// KarmaPerComment is karma awarded for posting a comment
	KarmaPerComment = 1
	// KarmaPerUpvote is karma awarded when comment is upvoted
	KarmaPerUpvote = 1
	// KarmaPerDownvote is karma removed when comment is downvoted
	KarmaPerDownvote = -1
)

var (
	// ErrCommentNotFound is returned when the target comment does not exist.
	ErrCommentNotFound = errors.New("comment not found")
	// ErrCommentClipNotFound is returned when the clip being commented on does not exist.
	ErrCommentClipNotFound = errors.New("clip not found")
)

// CommentValidationError reports a comment request the caller must correct.
type CommentValidationError struct {
	Message string
}

func (e *CommentValidationError) Error() string { return e.Message }

// CommentPermissionError reports a comment action the user is not allowed to take.
type CommentPermissionError struct {
	Message string
}

func (e *CommentPermissionError) Error() string { return e.Message }

func commentValidationError(format string, args ...any) error {
	return &CommentValidationError{Message: fmt.Sprintf(format, args...)}
}

func commentPermissionError(format string, args ...any) error {
	return &CommentPermissionError{Message: fmt.Sprintf(format, args...)}
}

// commentLookupError maps a CommentRepository.GetByID failure. The repository
// reports a missing row as an unwrapped "comment not found" error.
func commentLookupError(err error) error {
	if errors.Is(err, pgx.ErrNoRows) || err.Error() == ErrCommentNotFound.Error() {
		return ErrCommentNotFound
	}
	return fmt.Errorf("failed to load comment: %w", err)
}

// clipLookupError maps a ClipRepository.GetByID failure, which wraps pgx.ErrNoRows.
func clipLookupError(err error) error {
	if errors.Is(err, pgx.ErrNoRows) {
		return ErrCommentClipNotFound
	}
	return fmt.Errorf("failed to load clip: %w", err)
}

const creatorModerationHiddenCommentMessage = "This comment is hidden because your account is restricted from interacting with this creator's content."

// CommentService handles comment business logic
type CommentService struct {
	repo                *repository.CommentRepository
	clipRepo            *repository.ClipRepository
	userRepo            *repository.UserRepository
	markdown            goldmark.Markdown
	sanitizer           *bluemonday.Policy
	notificationService *NotificationService
	toxicityClassifier  *ToxicityClassifier
	creatorModeration   CreatorModerationChecker
}

// NewCommentService creates a new CommentService
func NewCommentService(repo *repository.CommentRepository, clipRepo *repository.ClipRepository, userRepo *repository.UserRepository, notificationService *NotificationService, toxicityClassifier *ToxicityClassifier) *CommentService {
	// Configure markdown processor
	md := goldmark.New(
		goldmark.WithExtensions(
			extension.Strikethrough,
			extension.Linkify,
			extension.Table,
		),
		goldmark.WithParserOptions(
			parser.WithAutoHeadingID(),
		),
		goldmark.WithRendererOptions(
			html.WithXHTML(),
			html.WithUnsafe(), // We'll sanitize with bluemonday instead
		),
	)

	// Configure HTML sanitizer - allow safe markdown subset
	sanitizer := bluemonday.UGCPolicy()
	sanitizer.AllowElements("p", "br", "strong", "em", "del", "code", "pre", "blockquote",
		"ul", "ol", "li", "a", "h1", "h2", "h3", "h4", "h5", "h6", "table", "thead",
		"tbody", "tr", "th", "td")
	sanitizer.AllowAttrs("href").OnElements("a")
	sanitizer.AllowAttrs("class").OnElements("code")
	sanitizer.RequireNoFollowOnLinks(true)
	sanitizer.RequireNoReferrerOnLinks(true)
	sanitizer.AddTargetBlankToFullyQualifiedLinks(true)

	return &CommentService{
		repo:                repo,
		clipRepo:            clipRepo,
		userRepo:            userRepo,
		markdown:            md,
		sanitizer:           sanitizer,
		notificationService: notificationService,
		toxicityClassifier:  toxicityClassifier,
	}
}

// SetCreatorModerationService configures creator-scoped moderation checks.
func (s *CommentService) SetCreatorModerationService(creatorModeration CreatorModerationChecker) {
	s.creatorModeration = creatorModeration
}

// CommentTreeNode represents a comment with nested replies
type CommentTreeNode struct {
	repository.CommentWithAuthor
	RenderedContent             string            `json:"rendered_content"`
	IsHiddenByCreatorModeration bool              `json:"is_hidden_by_creator_moderation"`
	CreatorModerationMessage    string            `json:"creator_moderation_message,omitempty"`
	Replies                     []CommentTreeNode `json:"replies,omitempty"`
}

// CreateCommentRequest represents a request to create a comment
type CreateCommentRequest struct {
	Content         string     `json:"content"`
	ParentCommentID *uuid.UUID `json:"parent_comment_id,omitempty"`
}

// ValidateCreateComment validates a comment creation request
func (s *CommentService) ValidateCreateComment(ctx context.Context, req *CreateCommentRequest, clipID uuid.UUID) error {
	// Validate content length
	content := strings.TrimSpace(req.Content)
	if len(content) < MinCommentLength {
		return commentValidationError("comment must be at least %d character(s)", MinCommentLength)
	}
	if len(content) > MaxCommentLength {
		return commentValidationError("comment must not exceed %d characters", MaxCommentLength)
	}

	// Check if clip exists
	_, err := s.clipRepo.GetByID(ctx, clipID)
	if err != nil {
		return clipLookupError(err)
	}

	// If replying to a parent comment, validate it
	if req.ParentCommentID != nil {
		parent, err := s.repo.GetByID(ctx, *req.ParentCommentID, nil)
		if err != nil {
			if err := commentLookupError(err); !errors.Is(err, ErrCommentNotFound) {
				return err
			}
			return commentValidationError("parent comment not found")
		}

		// Verify parent belongs to the same clip
		if parent.ClipID != clipID {
			return commentValidationError("parent comment does not belong to this clip")
		}

		// Check nesting depth
		depth, err := s.repo.GetNestingDepth(ctx, *req.ParentCommentID)
		if err != nil {
			return fmt.Errorf("failed to check nesting depth: %w", err)
		}

		if depth >= MaxNestingDepth {
			return commentValidationError("maximum nesting depth of %d reached", MaxNestingDepth)
		}
	}

	return nil
}

func (s *CommentService) creatorInteractionRestrictionForClip(ctx context.Context, clipID uuid.UUID, userID *uuid.UUID) (bool, string, error) {
	if s.creatorModeration == nil || userID == nil || *userID == uuid.Nil {
		return true, "", nil
	}
	if s.clipRepo == nil {
		return false, "", fmt.Errorf("clip repository is not configured")
	}

	clip, err := s.clipRepo.GetByID(ctx, clipID)
	if err != nil {
		return false, "", clipLookupError(err)
	}
	if clip.CreatorAccountID == nil || *clip.CreatorAccountID == uuid.Nil {
		return true, "", nil
	}

	allowed, message, err := s.creatorModeration.CanInteract(ctx, *clip.CreatorAccountID, *userID)
	if err != nil {
		return false, "", err
	}

	return allowed, message, nil
}

func (s *CommentService) creatorCommentRestrictionForClip(ctx context.Context, clipID uuid.UUID, userID *uuid.UUID) (bool, string, error) {
	if s.creatorModeration == nil || userID == nil || *userID == uuid.Nil {
		return true, "", nil
	}
	if s.clipRepo == nil {
		return false, "", fmt.Errorf("clip repository is not configured")
	}

	clip, err := s.clipRepo.GetByID(ctx, clipID)
	if err != nil {
		return false, "", clipLookupError(err)
	}
	if clip.CreatorAccountID == nil || *clip.CreatorAccountID == uuid.Nil {
		return true, "", nil
	}

	allowed, message, err := s.creatorModeration.CanComment(ctx, *clip.CreatorAccountID, *userID)
	if err != nil {
		return false, "", err
	}

	return allowed, message, nil
}

func (s *CommentService) applyCreatorModerationVisibility(ctx context.Context, clipID uuid.UUID, userID *uuid.UUID, nodes []CommentTreeNode) ([]CommentTreeNode, error) {
	allowed, _, err := s.creatorInteractionRestrictionForClip(ctx, clipID, userID)
	if err != nil || allowed {
		return nodes, nil
	}

	if userID == nil || *userID == uuid.Nil {
		return nodes, nil
	}
	for i := range nodes {
		s.markRestrictedComments(&nodes[i], *userID)
	}
	return nodes, nil
}

func (s *CommentService) markRestrictedComments(node *CommentTreeNode, userID uuid.UUID) {
	if node.UserID == userID {
		node.IsHiddenByCreatorModeration = true
		node.CreatorModerationMessage = creatorModerationHiddenCommentMessage
	}
	for i := range node.Replies {
		s.markRestrictedComments(&node.Replies[i], userID)
	}
}

// CreateComment creates a new comment
func (s *CommentService) CreateComment(ctx context.Context, req *CreateCommentRequest, clipID, userID uuid.UUID) (*repository.CommentWithAuthor, error) {
	// Check if user can comment (not suspended)
	canComment, err := s.userRepo.CanUserComment(ctx, userID)
	if err != nil {
		return nil, fmt.Errorf("failed to check comment privileges: %w", err)
	}
	if !canComment {
		// Get suspension details for better error message
		suspendedUntil, err := s.userRepo.GetCommentSuspensionInfo(ctx, userID)
		if err == nil && suspendedUntil != nil {
			// Check if it's a permanent suspension (year 9999)
			if suspendedUntil.Year() >= 9999 {
				return nil, commentPermissionError("your comment privileges have been permanently suspended. Please contact support if you believe this is a mistake")
			}
			return nil, commentPermissionError("your comment privileges are suspended until %s. Please contact support if you believe this is a mistake", suspendedUntil.Format("2006-01-02 15:04 MST"))
		}
		return nil, commentPermissionError("comment privileges are currently suspended. Please try again later or contact support if you believe this is a mistake")
	}

	if s.creatorModeration != nil {
		allowed, message, err := s.creatorCommentRestrictionForClip(ctx, clipID, &userID)
		if err != nil {
			return nil, err
		}
		if !allowed {
			return nil, &CreatorModerationError{Message: message}
		}
	}

	// Validate request
	if err := s.ValidateCreateComment(ctx, req, clipID); err != nil {
		return nil, err
	}

	// Create comment
	comment := &models.Comment{
		ID:              uuid.New(),
		ClipID:          clipID,
		UserID:          userID,
		ParentCommentID: req.ParentCommentID,
		Content:         strings.TrimSpace(req.Content),
		VoteScore:       0,
		ReplyCount:      0,
		IsEdited:        false,
		IsRemoved:       false,
		CreatedAt:       time.Now(),
		UpdatedAt:       time.Now(),
	}

	// Save to database
	if err := s.repo.Create(ctx, comment); err != nil {
		return nil, fmt.Errorf("failed to create comment: %w", err)
	}

	// Auto-upvote: Create an upvote from the comment creator
	// This encourages engagement and shows creator approval
	// Note: We call the repository method directly instead of s.VoteOnComment() to avoid
	// giving the user karma for voting on their own comment. The VoteOnComment service
	// method awards karma to the comment author, which would be circular in this case.
	if err := s.repo.VoteOnComment(ctx, userID, comment.ID, 1); err != nil {
		// Log error but don't fail the comment creation
		fmt.Printf("Warning: failed to auto-upvote comment for user %s: %v\n", userID, err)
	}

	// Award karma to user
	if err := s.repo.UpdateUserKarma(ctx, userID, KarmaPerComment); err != nil {
		// Log error but don't fail the comment creation
		fmt.Printf("Warning: failed to update karma for user %s: %v\n", userID, err)
	}

	// Get clip for creator notification
	clip, err := s.clipRepo.GetByID(ctx, clipID)
	if err == nil && clip.CreatorID != nil && s.notificationService != nil {
		// Send notification to clip creator about the comment
		if err := s.notificationService.NotifyClipComment(ctx, clipID, userID, *clip.CreatorID); err != nil {
			// Log error but don't fail the comment creation
			fmt.Printf("Warning: failed to send clip comment notification: %v\n", err)
		}
	}

	// Send notification for reply if this is a reply to a parent comment
	if s.notificationService != nil && req.ParentCommentID != nil {
		if err := s.notificationService.NotifyCommentReply(ctx, clipID, *req.ParentCommentID, userID); err != nil {
			// Log error but don't fail the comment creation
			fmt.Printf("Warning: failed to send reply notification: %v\n", err)
		}
	}

	// Perform toxicity classification (async - don't block comment creation)
	if s.toxicityClassifier != nil {
		detachedCtx := context.WithoutCancel(ctx)
		go func() {
			// Create a new context with timeout for async processing
			asyncCtx, cancel := context.WithTimeout(detachedCtx, 30*time.Second)
			defer cancel()

			// Classify the comment content
			score, err := s.toxicityClassifier.ClassifyComment(asyncCtx, comment.Content)
			if err != nil {
				// Log error but don't fail - this is a non-critical enhancement
				fmt.Printf("Warning: failed to classify comment %s for toxicity: %v\n", comment.ID, err)
				return
			}

			// Record the prediction for metrics
			if err := s.toxicityClassifier.RecordPrediction(asyncCtx, comment.ID, score); err != nil {
				fmt.Printf("Warning: failed to record toxicity prediction for comment %s: %v\n", comment.ID, err)
				// Continue even if recording fails
			}

			// Note: The database trigger will automatically add high-confidence toxic comments
			// to the moderation queue when RecordPrediction inserts into toxicity_predictions.
			// No need to call AddToModerationQueue explicitly here.
		}()
	}

	// Fetch the complete comment with author info and vote status
	commentWithAuthor, err := s.repo.GetByID(ctx, comment.ID, &userID)
	if err != nil {
		// If we can't get the full comment after creation, this is a serious issue.
		// Return an error since the API contract expects a complete CommentWithAuthor
		// with author info and vote status, which we cannot provide.
		return nil, fmt.Errorf("failed to fetch created comment with author info: %w", err)
	}

	return commentWithAuthor, nil
}

// UpdateComment updates a comment's content
func (s *CommentService) UpdateComment(ctx context.Context, commentID, userID uuid.UUID, content string, isAdmin bool) error {
	// Validate content length
	content = strings.TrimSpace(content)
	if len(content) < MinCommentLength {
		return commentValidationError("comment must be at least %d character(s)", MinCommentLength)
	}
	if len(content) > MaxCommentLength {
		return commentValidationError("comment must not exceed %d characters", MaxCommentLength)
	}

	// Get the comment
	comment, err := s.repo.GetByID(ctx, commentID, nil)
	if err != nil {
		return commentLookupError(err)
	}
	if s.creatorModeration != nil {
		allowed, message, err := s.creatorCommentRestrictionForClip(ctx, comment.ClipID, &userID)
		if err != nil {
			return err
		}
		if !allowed {
			return &CreatorModerationError{Message: message}
		}
	}

	// Check if user can edit
	if !isAdmin && comment.UserID != userID {
		return commentPermissionError("you can only edit your own comments")
	}

	// Check edit time window (unless admin)
	if !isAdmin {
		canEdit, err := s.repo.CanUserEdit(ctx, commentID, userID, EditWindowMinutes)
		if err != nil {
			return fmt.Errorf("failed to check edit permission: %w", err)
		}
		if !canEdit {
			return commentPermissionError("edit window of %d minutes has expired", EditWindowMinutes)
		}
	}

	// Update the comment
	if err := s.repo.Update(ctx, commentID, content); err != nil {
		return fmt.Errorf("failed to update comment: %w", err)
	}

	return nil
}

// DeleteComment soft-deletes a comment
func (s *CommentService) DeleteComment(ctx context.Context, commentID, userID uuid.UUID, role string, reason *string) error {
	// Get the comment
	comment, err := s.repo.GetByID(ctx, commentID, nil)
	if err != nil {
		return commentLookupError(err)
	}

	// Determine if this is a moderator/admin action
	isMod := role == "moderator" || role == "admin"
	isAuthor := comment.UserID == userID

	if !isMod && !isAuthor {
		return commentPermissionError("you can only delete your own comments")
	}

	// Delete the comment
	if err := s.repo.Delete(ctx, commentID, isMod && !isAuthor, reason); err != nil {
		return fmt.Errorf("failed to delete comment: %w", err)
	}

	// Remove karma from user if author deleted their own comment
	if isAuthor {
		if err := s.repo.UpdateUserKarma(ctx, comment.UserID, -KarmaPerComment); err != nil {
			fmt.Printf("Warning: failed to update karma for user %s: %v\n", comment.UserID, err)
		}
	}

	return nil
}

// VoteOnComment creates or updates a vote on a comment
func (s *CommentService) VoteOnComment(ctx context.Context, commentID, userID uuid.UUID, voteType int16) error {
	// Validate vote type
	if voteType != 1 && voteType != -1 && voteType != 0 {
		return commentValidationError("invalid vote type: must be 1 (upvote), -1 (downvote), or 0 (remove vote)")
	}

	// Get the comment
	comment, err := s.repo.GetByID(ctx, commentID, nil)
	if err != nil {
		return commentLookupError(err)
	}
	if s.creatorModeration != nil {
		allowed, message, err := s.creatorInteractionRestrictionForClip(ctx, comment.ClipID, &userID)
		if err != nil {
			return err
		}
		if !allowed {
			return &CreatorModerationError{Message: message}
		}
	}

	// Get previous vote
	prevVote, err := s.repo.GetUserVote(ctx, userID, commentID)
	if err != nil {
		return fmt.Errorf("failed to get previous vote: %w", err)
	}

	// Handle vote removal
	if voteType == 0 {
		if prevVote != nil {
			if err := s.repo.RemoveVote(ctx, userID, commentID); err != nil {
				return fmt.Errorf("failed to remove vote: %w", err)
			}

			// Update karma (reverse previous vote)
			var karmaDelta int
			if *prevVote == 1 {
				karmaDelta = -KarmaPerUpvote
			} else {
				karmaDelta = -KarmaPerDownvote
			}
			if err := s.repo.UpdateUserKarma(ctx, comment.UserID, karmaDelta); err != nil {
				fmt.Printf("Warning: failed to update karma for user %s: %v\n", comment.UserID, err)
			}
		}
		return nil
	}

	// Create or update vote
	if err := s.repo.VoteOnComment(ctx, userID, commentID, voteType); err != nil {
		return fmt.Errorf("failed to vote on comment: %w", err)
	}

	// Update karma
	var karmaDelta int
	if prevVote != nil {
		// Reverse previous vote and apply new vote
		if *prevVote == 1 {
			karmaDelta = -KarmaPerUpvote
		} else {
			karmaDelta = -KarmaPerDownvote
		}
	}

	if voteType == 1 {
		karmaDelta += KarmaPerUpvote
	} else {
		karmaDelta += KarmaPerDownvote
	}

	if karmaDelta != 0 {
		if err := s.repo.UpdateUserKarma(ctx, comment.UserID, karmaDelta); err != nil {
			fmt.Printf("Warning: failed to update karma for user %s: %v\n", comment.UserID, err)
		}
	}

	return nil
}

// ListComments retrieves comments for a clip with sorting
func (s *CommentService) ListComments(ctx context.Context, clipID uuid.UUID, sortBy string, limit, offset int, userID *uuid.UUID) ([]CommentTreeNode, error) {
	// Get top-level comments
	comments, err := s.repo.ListByClipID(ctx, clipID, sortBy, limit, offset, userID)
	if err != nil {
		return nil, fmt.Errorf("failed to list comments: %w", err)
	}

	// Return empty slice if no comments (not nil)
	if len(comments) == 0 {
		return []CommentTreeNode{}, nil
	}

	// Build tree nodes with rendered content
	var nodes []CommentTreeNode
	for _, c := range comments {
		node := CommentTreeNode{
			CommentWithAuthor: c,
			RenderedContent:   s.RenderMarkdown(c.Content),
			Replies:           []CommentTreeNode{},
		}
		nodes = append(nodes, node)
	}

	return s.applyCreatorModerationVisibility(ctx, clipID, userID, nodes)
}

// ListCommentsWithReplies retrieves comments for a clip with optional nested replies
func (s *CommentService) ListCommentsWithReplies(ctx context.Context, clipID uuid.UUID, sortBy string, limit, offset int, userID *uuid.UUID, includeReplies bool) ([]CommentTreeNode, error) {
	// Get top-level comments
	comments, err := s.repo.ListByClipID(ctx, clipID, sortBy, limit, offset, userID)
	if err != nil {
		return nil, fmt.Errorf("failed to list comments: %w", err)
	}

	// Return empty slice if no comments (not nil)
	if len(comments) == 0 {
		return []CommentTreeNode{}, nil
	}

	nodes := make([]CommentTreeNode, len(comments))
	for i, c := range comments {
		nodes[i] = CommentTreeNode{
			CommentWithAuthor: c,
			RenderedContent:   s.RenderMarkdown(c.Content),
			Replies:           []CommentTreeNode{},
		}
	}

	if includeReplies {
		if err := s.attachReplies(ctx, nodes, userID); err != nil {
			return nil, fmt.Errorf("failed to build reply tree: %w", err)
		}
	}

	return s.applyCreatorModerationVisibility(ctx, clipID, userID, nodes)
}

// Limits for reply trees loaded with a comment page.
const (
	maxRepliesPerParent  = 50
	maxRepliesPerRequest = 1000
)

// attachReplies loads replies below the given top-level nodes up to
// MaxNestingDepth, using one query per depth level instead of one per comment.
func (s *CommentService) attachReplies(ctx context.Context, roots []CommentTreeNode, userID *uuid.UUID) error {
	// Pointers into the tree for the current level, keyed by comment ID.
	level := make(map[uuid.UUID]*CommentTreeNode, len(roots))
	for i := range roots {
		level[roots[i].ID] = &roots[i]
	}

	loaded := 0
	for depth := 1; depth < MaxNestingDepth && len(level) > 0 && loaded < maxRepliesPerRequest; depth++ {
		parentIDs := make([]uuid.UUID, 0, len(level))
		for id := range level {
			parentIDs = append(parentIDs, id)
		}
		replies, err := s.repo.GetRepliesForParents(ctx, parentIDs, maxRepliesPerParent, userID)
		if err != nil {
			return fmt.Errorf("failed to get replies: %w", err)
		}
		if remaining := maxRepliesPerRequest - loaded; len(replies) > remaining {
			replies = replies[:remaining]
		}
		loaded += len(replies)

		for _, r := range replies {
			parent := level[*r.ParentCommentID]
			parent.Replies = append(parent.Replies, CommentTreeNode{
				CommentWithAuthor: r,
				RenderedContent:   s.RenderMarkdown(r.Content),
				Replies:           []CommentTreeNode{},
			})
		}

		// Take pointers only after every append to a parent's slice is done.
		next := make(map[uuid.UUID]*CommentTreeNode, len(replies))
		for _, parent := range level {
			for i := range parent.Replies {
				next[parent.Replies[i].ID] = &parent.Replies[i]
			}
		}
		level = next
	}
	return nil
}

// GetReplies retrieves replies to a comment
func (s *CommentService) GetReplies(ctx context.Context, parentID uuid.UUID, limit, offset int, userID *uuid.UUID) ([]CommentTreeNode, error) {
	parentComment, err := s.repo.GetByID(ctx, parentID, nil)
	if err != nil {
		return nil, fmt.Errorf("failed to load parent comment: %w", err)
	}
	replies, err := s.repo.GetReplies(ctx, parentID, limit, offset, userID)
	if err != nil {
		return nil, fmt.Errorf("failed to get replies: %w", err)
	}

	// Build tree nodes with rendered content
	var nodes []CommentTreeNode
	for _, r := range replies {
		node := CommentTreeNode{
			CommentWithAuthor: r,
			RenderedContent:   s.RenderMarkdown(r.Content),
			Replies:           []CommentTreeNode{},
		}
		nodes = append(nodes, node)
	}

	return s.applyCreatorModerationVisibility(ctx, parentComment.ClipID, userID, nodes)
}

// RenderMarkdown processes and sanitizes markdown content
func (s *CommentService) RenderMarkdown(content string) string {
	// If content is removed/deleted, don't process markdown
	if content == "[deleted]" || content == "[removed]" {
		return content
	}

	var buf bytes.Buffer
	if err := s.markdown.Convert([]byte(content), &buf); err != nil {
		// On error, return plain text
		return content
	}

	// Sanitize HTML
	sanitized := s.sanitizer.Sanitize(buf.String())
	return sanitized
}
