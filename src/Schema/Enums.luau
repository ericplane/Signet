--!strict
-- Enum nodes and lookup tables are built on first use. Unknown values can mean the
-- peers run different engine versions.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Node = require(script.Parent.Node)

export type EnumTable = {
	Name: string,
	ByValue: { [number]: EnumItem }, -- dense item lookup
	Enum: any, -- EnumType identity for the sender's check
}

-- GENERATED (635 names from Schema/EnumTypes.luau). Do not edit by hand.
local NAMES = [[
	AccessModifierType AccessoryType ActionOnAutoResumeSync ActionOnStopSync ActionType ActivePayerStatus
	ActuatorRelativeTo ActuatorType AdAvailabilityResult AdEventType AdFormat AdShape AdTeleportMethod AdUIEventType
	AdUIType AdUnitStatus AdornCullingMode AdornShading AgeCheckStatus AlignType AlphaMode AnalyticsCustomFieldKeys
	AnalyticsEconomyAction AnalyticsEconomyFlowType AnalyticsEconomyTransactionType AnalyticsLogLevel
	AnalyticsProgressionStatus AnalyticsProgressionType AnimatedImagePlaybackState AnimatedImageScaleType
	AnimationClipFromVideoStatus AnimationNodeBlend2DInputMode AnimationNodeBlendMode AnimationNodeInterruptible
	AnimationNodePhaseSync AnimationNodePlayMode AnimationNodeTransitionType AnimationNodeTransitionWhen
	AnimationNodeType AnimationNodeWaitFor AnimationPriority AnimationValueNodeType AnimatorRetargetingMode
	AnnotationChannelContentPreference AnnotationEditingMode AnnotationPlaceContentPreference AnnotationRequestStatus
	AnnotationRequestType AntiAliasing AppLifecycleManagerState AppShellActionType AppShellFeature AppUpdateStatus
	ApplyShadowMode ApplyStrokeMode AspectType AssetCreatorType AssetFetchStatus AssetRepresentation AssetType
	AssetTypeVerification AudioApiRollout AudioCaptureMode AudioChannelLayout AudioFilterType AudioPositionType
	AudioSampleFormat AudioSimulationFidelity AudioSubType AudioWindowSize AuthorityMode AutoIndentRule AutomaticSize
	AvatarAssetType AvatarChatServiceFeature AvatarContextMenuOption AvatarGenerationError AvatarItemType
	AvatarPromptResult AvatarSettingsAccessoryLimitMethod AvatarSettingsAccessoryMode AvatarSettingsAnimationClipsMode
	AvatarSettingsAnimationPacksMode AvatarSettingsAppearanceMode AvatarSettingsBuildMode
	AvatarSettingsCharacterControllerMode AvatarSettingsClothingMode AvatarSettingsCollisionMode
	AvatarSettingsCustomAccessoryMode AvatarSettingsCustomBodyType AvatarSettingsCustomClothingMode
	AvatarSettingsHitAndTouchDetectionMode AvatarSettingsJumpMode AvatarSettingsLegacyCollisionMode
	AvatarSettingsScaleMode AvatarThumbnailCustomizationType AvatarUnificationMode Axis BasicMeshPartShape BenefitType
	BinType BodyPart BodyPartR15 BorderMode BorderStrokePosition BranchStatus BreakReason BreakpointRemoveReason
	BulkMoveMode BundleType Button ButtonStyle CageType CameraMode CameraNavigationModel CameraPanMode
	CameraSpeedAdjustBinding CameraType CanCollaborateError CaptureGalleryPermission CaptureType CatalogCategoryFilter
	CatalogSortAggregation CatalogSortType CellBlock CellMaterial CellOrientation CenterDialogType CharacterControlMode
	ChatCallbackType ChatColor ChatMode ChatPrivacyMode ChatRestrictionStatus ChatStyle ChatVersion
	ClientAnimatorThrottlingMode CloseReason CollaboratorStatus CollisionFidelity CommandPermission CompileTarget
	CompletionAcceptanceBehavior CompletionItemKind CompletionItemTag CompletionTriggerKind CompositeValueCurveType
	CompressionAlgorithm ComputerCameraMovementMode ComputerMovementMode ConfigSnapshotErrorState ConnectionError
	ConnectionState ContentSourceType ContextActionPriority ContextActionResult ControlMode CoreGuiType
	CreateAssetResult CreateContentResult CreateOutfitFailure CreatorType CreatorTypeFilter CurrencyType
	CustomCameraMode DataModelChangeType DataModelExtractorFileType DataStoreRequestType DebugBreakModeType
	DebuggerEndReason DebuggerExceptionBreakMode DebuggerFrameType DebuggerPauseReason DebuggerResumeType
	DebuggerStatus DefaultScriptSyncFileType DevCameraOcclusionMode DevComputerCameraMovementMode
	DevComputerMovementMode DevTouchCameraMovementMode DevTouchMovementMode DeveloperMemoryTag DeviceFeatureType
	DeviceForm DeviceLevel DeviceSimulatorScalingMode DeviceType DialogBehaviorType DialogPurpose DialogTone
	DigitsRigDescriptionSide DiscountType DisplayScalingMode DisplaySize DistanceAttenuationMode DomainType
	DominantAxis DraftStatusCode DragDetectorDragStyle DragDetectorPermissionPolicy DragDetectorResponseStyle
	DraggerCoordinateSpace DraggerMovementMode DraggingScrollBar EasingDirection EasingStyle EditableStatus
	ElasticBehavior EmitterPositionType EngagementLevel EngineFolder EnviromentalPhysicsThrottle
	ExperienceActivationStatus ExperienceAuthScope ExperienceEventStatus ExperienceStateCaptureSelectionMode
	ExperienceStateRecordingLoadMode ExperienceStateRecordingLoadSourceType ExperienceStateRecordingPlaybackMode
	ExplosionType ExternalEditorMode FACSDataLod FacialAgeEstimationResultType FacialAnimationStreamingState
	FacsActionUnit FeatureRestrictionAbuseVector FeedbackType FieldOfViewMode FillDirection FilterErrorType
	FilterResult FilterType FinishRecordingOperation FluidFidelity FluidForces Font FontSize FontStyle FontWeight
	ForceLimitMode FormFactor FrameStyle FramerateManagerMode FriendRequestEvent FriendStatus FrustumStreamingMode
	FunctionalTestResult GameAvatarType GamepadType GearGenreSetting GearType GenerateMomentTextResult Genre
	GradientTileMode GradientType GraphicsMode GraphicsOptimizationMode GroupMembershipStatus GuiState GuiType
	HandlesStyle HapticEffectType HashAlgorithm HighlightDepthMode HorizontalAlignment HoverAnimateSpeed
	HttpCachePolicy HttpCompression HttpContentType HttpError HttpRequestType HumanoidCollisionType
	HumanoidDisplayDistanceType HumanoidHealthDisplayType HumanoidRigType HumanoidStateType IKCollisionsMode
	IKControlConstraintSupport IKControlType IXPLoadingStatus ImageAlphaType ImageCombineType InOut InfoType
	InitialDockState InputActionType InputBindingType InputSink InputType InstanceFileSyncStatus IntentReplicability
	IntermediateMeshGenerationResult InternalVideoUsage InterpolationThrottlingMode InviteState ItemLineAlignment
	JoinSource JointCreationMode KeyCode KeyCodeStringFormat KeyInterpolationMode KeywordFilterType KnownWindow
	LeftRight LexemeType LightingStyle Limb LineJoinMode ListDisplayMode ListenerLocation ListenerPositionType
	ListenerType LiveEditingAtomicUpdateResponse LiveEditingBroadcastMessageType LoadCharacterLayeredClothing
	LoadDynamicHeads LocationType LuauTypeCheckMode MakeupType MarketplaceBulkPurchasePromptStatus
	MarketplaceItemPurchaseStatus MarketplaceProductType MarkupKind MatchmakingType Material MaterialPattern
	MembershipType MergeResolution MergeStatus MeshAttribute MeshPartDetailLevel MeshPartHeadsAndAccessories
	MeshScaleUnit MeshType MessageType ModelLevelOfDetail ModelStreamingBehavior ModelStreamingMode
	ModerationResultCategory ModerationResultLabel ModerationStatus ModifierKey MouseBehavior MoveState MuteState
	NameOcclusion NegateOperationHiddenHistory NetworkOwnership NetworkStatus NoiseType NormalId NotificationButtonType
	OperationType OrientationAlignmentMode OutfitSource OutfitType OutputLayoutMode OverrideMouseIconBehavior
	PackagePermission PageMilestoneType PageType PartType ParticleEmitterShape ParticleEmitterShapeInOut
	ParticleEmitterShapeStyle ParticleFlipbookLayout ParticleFlipbookMode ParticleFlipbookTextureCompatible
	ParticleOrientation PathStatus PathWaypointAction PathfindingUseImprovedSearch PeoplePageLayout
	PerformanceOverlayMode PermissionLevelShown PhysicalConstraintType PhysicsSimulationRate PhysicsSteppingMethod
	PinExperienceStatus PioneerSource PlaceContentPreference PlacePublishType Platform PlaybackState PlayerActions
	PlayerCharacterDestroyBehavior PlayerChatType PlayerDataErrorState PlayerDataLoadFailureBehavior PlayerExitReason
	PlayerPlatformActivationStatus PlayerPlatformSpenderStatus PluginConnectionTargetType PoseEasingDirection
	PoseEasingStyle PositionAlignmentMode PredictionMode PredictionStatus PredictiveStreamingMode PreferredInput
	PreferredTextSize PrefetchDownloadStatus PrimalPhysicsSolver PrimitiveType PrivilegeType ProductLocationRestriction
	ProductPurchaseChannel ProductPurchaseDecision PromptCreateAssetResult PromptCreateAvatarResult
	PromptCreateOutfitResult PromptCreatePlatformContentResult PromptExperienceDetailsResult PromptLinkSharingResult
	PromptPublishAssetResult PropertyStatus ProximityPromptExclusivity ProximityPromptInputType ProximityPromptStyle
	PurchaseOption QualityLevel QueueDecision R15CollisionType RaycastFilterType ReadCapturesFromGalleryResult
	ReceiptDecision ReceiptType RecommendationActionType RecommendationDepartureIntent RecommendationImpressionType
	RecommendationItemContentType RecommendationItemVisibility RecommendationPreferenceTargetType
	RecommendationPreferenceType RejectCharacterDeletions RenderFidelity RenderPriority RenderingCacheOptimizationMode
	RenderingTestComparisonMethod ReplicateInstanceDestroySetting ResamplerMode ReservedHighlightId RestPose
	RestPoseModel ReturnKeyType ReverbType ReviewableContentState RibbonTool RigLabel RigScale RigType RollOffMode
	RolloutState RotationOrder RotationType RsvpStatus RtlTextSupport RunContext RunState RuntimeUndoBehavior
	SafeAreaCompatibility SalesTypeFilter SandboxedInstanceMode SaveAvatarThumbnailCustomizationFailure SaveFilter
	SavedQualitySetting ScaleType ScopeCheckResult ScreenInsets ScreenOrientation ScreenshotCaptureResult
	ScriptScannerUpdateType ScriptStoppedReason ScriptVariableScope ScrollBarInset ScrollState ScrollingDirection
	SecurityCapability SelectionBehavior SelectionRenderMode SelfViewPosition SensorMode SensorUpdateType
	ServerLiveEditingMode ServiceVisibility Severity ShowAdResult SignalBehavior SimulationMode SizeConstraint
	SlimTintMode SlimTranscoderStatus SlimViewContext SolverConvergenceMetricType SolverConvergenceVisualizationMode
	SortDirection SortOrder SpecialKey StartCorner StateObjectFieldType StateReferenceFrame Status StepFrequency
	StreamOutBehavior StreamingIntegrityMode StreamingPauseMode StrokeSizingMode StudioAction StudioCaptureBufferStatus
	StudioCaptureScreenshotFormat StudioCloseMode StudioDataModelType StudioPlaceUpdateFailureReason
	StudioScriptEditorColorCategories StudioScriptEditorColorPresets StudioStyleGuideColor StudioStyleGuideModifier
	Style SubscriptionExpirationReason SubscriptionPaymentStatus SubscriptionPeriod SubscriptionState SurfaceConstraint
	SurfaceGuiShape SurfaceGuiSizingMode SurfaceType SwipeDirection SystemThemeValue TableMajorAxis
	TeamCreateErrorState Technology TelemetryBackend TelemetryStandardizedField TeleportMethod TeleportResult
	TeleportState TeleportType TerrainAcquisitionMethod TerrainFace TerrainLiquidMergeOperation
	TerrainSolidMergeOperation TextChannelDisplayMode TextChatMessageStatus TextDirection TextFilterContext
	TextInputType TextTruncate TextXAlignment TextYAlignment TextureMode TextureQueryType ThreadPoolConfig
	ThrottlingPriority ThumbnailSize ThumbnailType TickCountSampleMethod TitleBarControlsPosition TitleBarMode
	TonemapperPreset TopBottom TouchCameraMovementMode TouchMovementMode TrackerError TrackerExtrapolationFlagMode
	TrackerFaceTrackingStatus TrackerLodFlagMode TrackerLodValueMode TrackerMode TrackerPromptEvent TrackerType
	TriStateBoolean TweenStatus UICaptureMode UIDragDetectorBoundingBehavior UIDragDetectorDragRelativity
	UIDragDetectorDragSpace UIDragDetectorDragStyle UIDragDetectorResponseStyle UIDragSpeedAxisMapping UIFlexAlignment
	UIFlexMode UITheme UiMessageType UpdateState UploadCaptureResult UsageContext UserAcquisitionSource UserCFrame
	UserIdMode UserInputState UserInputType UserNewReturningStatus UserReturnStatus VRComfortSetting
	VRControllerModelMode VRDeviceType VRLaserPointerMode VRSafetyBubbleMode VRScaling VRSessionState VRTouchpad
	VRTouchpadMode VelocityConstraintMode VerifiedLevel VerticalAlignment VerticalScrollBarPosition VibrationMotor
	VideoCaptureResult VideoCaptureStartedResult VideoDeviceCaptureQuality VideoError VideoSampleSize ViewMode
	VirtualCursorMode VirtualInputMode VoiceChatDistanceAttenuationType VoiceChatState VoiceClientLeaveReasons
	VoiceControlPath VoiceRccReconnectReason VolumetricAudio WaterDirection WaterForce WebSocketState
	WebStreamClientState WebStreamClientType WeldConstraintPreserve WhenUserFirstPlayed WhisperChatPrivacyMode
	WindSoundProfile WindowState WrapLayerAutoSkin WrapLayerDebugMode WrapTargetDebugMode ZIndexBehavior
]]

local Enums = {}

-- These enums need a third varint group.
Enums.Wide = table.freeze({ ReservedHighlightId = true }) :: { [string]: boolean }

function Enums.Groups(name: string): number
	return if Enums.Wide[name] then 3 else 2
end

local set: { [string]: boolean }? = nil
local nodes: { [string]: Shapes.SchemaNode } = {}
local tables: { [string]: EnumTable } = {}

local function names(): { [string]: boolean }
	local s = set
	if s == nil then
		local built: { [string]: boolean } = {}
		for name in string.gmatch(NAMES, "%S+") do
			built[name] = true
		end
		s = built
		set = built
	end
	return s :: { [string]: boolean }
end

function Enums.IsEnum(name: string): boolean
	return type(name) == "string" and names()[name] == true
end

function Enums.Node(name: string): Shapes.SchemaNode
	local node = nodes[name]
	if node then
		return node
	end
	if not Enums.IsEnum(name) then
		error(`Signet: t.EnumItem.{tostring(name)} is not a Roblox enum`, 3)
	end
	node = Node.Leaf("EnumItem", { EnumName = name })
	nodes[name] = node
	return node
end

--- Resolve from the running engine on first use so newer items remain available.
function Enums.Table(name: string): EnumTable
	local tab = tables[name]
	if tab then
		return tab
	end
	local enum = (Enum :: any)[name]
	local byValue: { [number]: EnumItem } = {}
	for _, item in enum:GetEnumItems() do
		local value = item.Value
		-- As in Enum:FromValue, the first item wins when aliases share a value.
		if byValue[value] == nil then
			byValue[value] = item
		end
	end
	tab = { Name = name, ByValue = byValue, Enum = enum }
	tables[name] = tab
	return tab
end

function Enums.Names(): { string }
	local out = {}
	for name in names() do
		table.insert(out, name)
	end
	table.sort(out)
	return out
end

return Enums
