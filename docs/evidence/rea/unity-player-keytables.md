# Unity 引擎键表 与 内部旋钮(取自运行中进程内存, 2026-12-09)

> 引擎模块 `UnityPlayer_LVB_IBT.dll` 被 **VMProtect** 加固(段 `.vmp0`/`.vmp1`,
> objdump 看到的段大小全为 0), 磁盘字符串加密, rea/Ghidra/strings/grep 全部查不到。
> 下面的表是**进程内存里的明文**, 由 `scripts/unity_keys.py` 提取。

## 1. Unity 引擎原生命令行键表(每 64 字节一格)

| 地址 | 键 |
|---|---|
| 0x3b3ef8 | `gfx-enable-gfx-jobs` |
| 0x3b3f38 | `gfx-enable-native-gfx-jobs` |
| 0x3b3f78 | `wait-for-native-debugger` |
| 0x3b3fb8 | `hdr-display-enabled` |
| 0x3b3ff8 | `gc-max-time-slice` |
| 0x3b4038 | `customized-thread-max` |
| 0x3b4078 | `enableconcurrentio` |
| 0x3b40b8 | `compresscachesize` |
| 0x3b40f8 | `enableFastPhysxInteractionOptim` |
| 0x3b4138 | `NeedPresentThread` |

## 2. 游戏自定义键(游戏自己的 C# 解析)

```
1635443448     vr-enabled
1635443459     debug
1635443490     play-enabled=1
1635443505     gc-max-
1635443538     read-max=8
1635443549     enableconcu
1635443586     e=10485760
1635443597     enablerende
1635443637     enableskipdisabledp
1635443682     bleAssetBundleLoadFrom
1635443728     10485760
1635443737     stPhysxInteract
1635443778     ad=1
1635443783     enableUseStaticSa
1635443826     l-hook-streamline=1
1635443875     XeSS_EnableDx11=1
1635443922     bleAsyncDeleteParsedFo
1635443970     leSubProgramCodeOpt=0
1635444018     eSRPBatcherInfoCache=1
1635444066     shaderDebugInfoMemoryT
1635444114     input-worker-thread=1
1635444168     XeSS_EnableDx11
1635444360     enableMemAlloc
1635444640     15374
1635444696     dts-mode
1635444840     EnableAsyncRTSO
1635444968     enableUseStaticSamplers
1635445032     enableSwitchD3D12SwapChain
1635445096     enableLoadAssetDirectly
1635445160     enableAsyncDeleteParsedForm
1635445224     enableSubProgramCodeOpt
1635445288     enableAsyncSDFFont
1635445352     enableSRPBatcherInfoCache
1635445416     disableDefragmentation
1635445480     shaderDebugInfoMemoryThreshold
1635445544     input-worker-thread
1635445608     FileCacherPrefetch
1635445672     enablePersistentManagerOptimize
1635445840     WINE_HOST_XDG_RUNTIME_DIR=/run/user/1001
1635445904     AMD_VK_PIPELINE_CACHE_FILENAME=steamapp_shader_cache
1635445968     AT_SPI_BUS_ADDRESS=unix:path=/run/flatpak/at-spi-bus
1635446032     DBUS_SESSION_BUS_ADDRESS=unix:path=/run/flatpak/bus
1635446096     DISABLE_LAYER_AMD_SWITCHABLE_GRAPHICS_1=1
1635446160     ENABLE_VK_LAYER_VALVE_steam_fossilize_1=1
1635446224     GI_TYPELIB_PATH=/app/lib/girepository-1.0
1635446288     ICEAUTHORITY=/run/user/1001/iceauth_VdVFho
1635446352     INVOCATION_ID=0b2c087f703d4e00b029673a1ff883a3
1635446416     MEMORY_PRESSURE_WRITE=c29tZSAyMDAwMDAgMjAwMDAwMAA=
1635446480     PAM_KWALLET5_LOGIN=/run/user/1001/kwallet5.socket
1635446544     PROTON_CRASH_REPORT_DIR=/tmp/proton_crashreports
1635446608     PULSE_CLIENTCONFIG=/run/flatpak/pulse/config
1635446672     PULSE_SERVER=unix:/run/flatpak/pulse/native
1635446736     PYTHONPATH=/app/utils/lib/python3.13/site-packages
1635446800     SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD=1
1635446864     STEAMVIDEOTOKEN=129
1635446884     32f5h290g53047gv5034nbvt923b
1635447120     UnityPlayer_LVB_IBT.dll
1635447224     superil2cpp
1635447272     onlyCheckSM64
```

## 3. boot.config 的 31 个键 -> Unity 内部属性

**有对应** = 引擎确实按这个名字读(键名与内部属性名同源)。

| boot.config 键 | 内部属性 |
|---|---|
| `hdr-display-enabled` | `hdr` |
| `enableconcurrentio` | `EnableConcurrentIO` |
| `enablerenderingcommandbuffertempalloc` | `EnableRenderingCommandBufferTempAlloc` |
| `enableskipdisabledparticlesystemmodules` | `EnableSkipDisabledParticleSystemModules` |
| `enableFastPhysxInteractionOptim` | `EnableFastPhysxInteractionOptim` |
| `enableAsyncDeleteParsedForm` | `EnableAsyncDeleteParsedForm` |
| `enableAsyncSDFFont` | `EnableAsyncSDFFont` |
| `shaderDebugInfoMemoryThreshold` | `shader` |
| `EnableAsyncRTSO` | `EnableAsyncRTSO` |
| `enablePersistentManagerOptimize` | `EnablePersistentManagerOptimize` |

**无对应**(引擎原生表里的键, 或由游戏代码自己解析):

```
gfx-enable-gfx-jobs
gfx-enable-native-gfx-jobs
wait-for-native-debugger
vr-enabled
gc-max-time-slice
customized-thread-max
compresscachesize
enableAssetBundleLoadFromAsyncOperationPriority
NeedPresentThread
enableUseStaticSamplers
gfx-disable-manual-hook-streamline
enableSwitchD3D12SwapChain
XeSS_EnableDx11
enableLoadAssetDirectly
enableMemAlloc
enableSubProgramCodeOpt
enableSRPBatcherInfoCache
disableDefragmentation
dts-mode
input-worker-thread
FileCacherPrefetch
```

## 4. 内存/渲染相关内部属性 408 个

标记 [外部可达] 的能通过 boot.config 改; 其余**外部改不了**,
要动它们只能改游戏代码路径或二进制(即"把大游戏修成小游戏"的真正战场)。

| 属性 | 外部可达 |
|---|---|
| `AdvancedClothSimulateLerpFactor` | — |
| `AdvancedClothUpdateFrequency` | — |
| `AssetsGCThreadNum` | — |
| `AsyncReadActiveThreadCount` | — |
| `AvifDecoderMaxThreadCount` | — |
| `ChainNodeScale` | — |
| `CurrentCacheFileCount` | — |
| `CurrentCacheHitRatio` | — |
| `CurrentThreadedObjectActivationQueueSize` | — |
| `DisableMainThreadCheck` | — |
| `EnableAsyncUploadSyncRead` | — |
| `EnableCanvasSkipRestoringClipKeyword` | — |
| `EnableClothFastClone` | — |
| `EnableEnableDirectCopyBuffer` | — |
| `EnableGCDev` | — |
| `EnableGeometryJobClothUpload` | — |
| `EnableLineOrTrailRendererTextureStreaming` | — |
| `EnableLoadRemainingPreallocatedObjectsOneByOne` | — |
| `EnableMeshAnimCompressionOpt` | — |
| `EnableNewFileCache` | — |
| `EnableRendererUpdateManagerAdditionalJobs` | — |
| `EnableRenderingCommandBufferTempAlloc` | [外部可达] |
| `EnableShaderCompileCache` | — |
| `EnableSkipDisabledParticleSystemModules` | [外部可达] |
| `EnableTextureStreamingUpdateRenderersJob` | — |
| `EnableThreadedShaderImport` | — |
| `EnableUnloadUnusedAssetsMT` | — |
| `FixedClothUpdateFrameEnable` | — |
| `FixedNotTex2DInStreaming` | — |
| `INTERNAL_currentRenderPipeline` | — |
| `INTERNAL_defaultRenderPipeline` | — |
| `INTERNAL_renderPipeline` | — |
| `IncrementableGCDuringPhysx` | — |
| `JobWorkerMaximumCount` | — |
| `LXCacheSize` | — |
| `MaxPremappedBufferSize` | — |
| `MessagePoolSizeGrowthFactor` | — |
| `ParticleNameFilterCount` | — |
| `PreventAddRemoveRenderer` | — |
| `ReceivedMessagePoolSize` | — |
| `RenderNodeQueueCleanupJobThreshold` | — |
| `SentMessagePoolSize` | — |
| `TextureStreamingFrequencyValue` | — |
| `TextureStreamingJobJobEnable` | — |
| `ThreadAwakeTimeout` | — |
| `ThreadPoolSize` | — |
| `UVScale_Injected` | — |
| `UdpSocketReceiveBufferMaxSize` | — |
| `UseBendingConstraint` | — |
| `WebSocketReceiveBufferMaxSize` | — |
| `activeTexture` | — |
| `activeVertexStreamsCount` | — |
| `actualRenderingPath` | — |
| `additionalClothColliderLocalAxisMask_Injected` | — |
| `additionalSolverIterationScale` | — |
| `additionalSolverWorkerThreadsRemain` | — |
| `additionalVertexStreams` | — |
| `aliveParticleCount` | — |
| `allowThreadedTextureCreation` | — |
| `alphamapTextureCount` | — |
| `assetBundle` | — |
| `associatedAlphaSplitTexture` | — |
| `asyncUploadBufferSize` | — |
| `asyncUploadPersistentBuffer` | — |
| `asyncUploadTimeSlice` | — |
| `avatarRenderRoot` | — |
| `bakedTexture` | — |
| `baumgarteScale` | — |
| `baumgarteTOIScale` | — |
| `bindTextureMS` | — |
| `blackTexture` | — |
| `cacheCount` | — |
| `cachedSortingLayerValue` | — |
| `calculatedMipmapLevel` | — |
| `cameraVelocityScale` | — |
| `clothAdditionalSolverFrequencyScale` | — |
| `clothBoundTestThreshold` | — |
| `clothCapsuleColliders` | — |
| `clothColliderSyncToggle` | — |
| `clothCookingOfflineToggle` | — |
| `clothFreezingToggle` | — |
| `clothGravity_Injected` | — |
| `clothInstance` | — |
| `clothInvalidVerticeTestCount` | — |
| `clothLightEnabledToggle` | — |
| `clothLodThresholds_Injected` | — |
| `clothMaxVisibleDistance` | — |
| `clothMultithreadedToggle` | — |
| `clothScale_Injected` | — |
| `clothSkinningJobToggle` | — |
| `clothSolverFrequency` | — |
| `clothSphereColliders` | — |
| `clothSpherePairColliders` | — |
| `clothSupportRuntimeMeshToggle` | — |
| `clothType` | — |
| `clothVisibleDistance` | — |
| `clothWindPhaseNoiseToggle` | — |
| `clothWindToggle` | — |
| `collisionBouncingScale` | — |
| `collisionMassScale` | — |
| `commandBufferCount` | — |
| `compressed` | — |
| `compressedHolesFormat` | — |
| `compressionEnabled` | — |
| `connectedMassScale` | — |
| `contactArrowScale` | — |
| `contactMotionAsDetectionRadiusScale` | — |
| `correctionScale` | — |
| `currentCacheForWriting_Injected` | — |
| `currentTextureMemory` | — |
| `customBakedTexture` | — |
| `customForceParticleScales` | — |
| `customForceScale` | — |
| `defaultCache_Injected` | — |
| `defaultSolverIterations` | — |
| `defaultSolverVelocityIterations` | — |
| `defaultTexture` | — |
| `defaultTextureHDRDecodeValues_Injected` | — |
| `deformInterleaveThreadCount` | — |
| `deformMeshScale` | — |
| `deformParticlesChunkSize` | — |
| `depthTextureMode` | — |
| `desiredMipmapLevel` | — |
| `desiredTextureMemory` | — |
| `deviceEyeTextureDimension` | — |
| `dieWithParticles_Injected` | — |
| `diffuseTexture` | — |
| `disableBackbufferMSAA` | — |
| `disableLegacyRenderer` | — |
| `distanceScale` | — |
| `doubleBuffered` | — |
| `dynamicRestLengthScale` | — |
| `edgeEvaluateRadiusScale` | — |
| `editorRenderFlags` | — |
| `enableAllocationCallstacks` | — |
| `enableClothDebugLog` | — |
| `enableComputeDeformingCloth` | — |
| `enableHolesTextureCompression` | — |
| `enableMotionConstraintForAllParticles` | — |
| `enableTextureStreamingFrequency` | — |
| `eyeTextureDesc_Injected` | — |
| `eyeTextureHeight` | — |
| `eyeTextureResolutionScale` | — |
| `eyeTextureWidth` | — |
| `fixedUnscaledDeltaTime` | — |
| `fixedUnscaledTime` | — |
| `fixedUnscaledTimeAsDouble` | — |
| `fogColor_Injected` | — |
| `forceIntoRenderTexture` | — |
| `forceMatrixRecalculationPerRender` | — |
| `forceRenderingOff` | — |
| `forceScale` | — |
| `freeUnusedRenderingResources` | — |
| `gameViewRenderMode` | — |
| `globalChainRendererCount` | — |
| `globalClothWindDensity` | — |
| `globalClothWindDirection_Injected` | — |
| `globalClothWindDrag` | — |
| `globalClothWindFluctuation` | — |
| `globalClothWindLift` | — |
| `globalClothWindPower` | — |
| `globalClothWindTBFrequency` | — |
| `globalClothWindTBIntensity` | — |
| `globalExtrudedRendererCount` | — |
| `globalMeshRendererCount` | — |
| `globalRenderPipeline` | — |
| `globalThreadCount` | — |
| `globalTimeScale` | — |
| `globalUpdateChainRendererInJobThread` | — |
| `globalUpdateExtrudedRendererInJobThread` | — |
| `globalUpdateMeshRendererInJobThread` | — |
| `globalWindScaled` | — |
| `gravityScale` | — |
| `grayTexture` | — |
| `heightScaleFactor` | — |
| `heightmapScale_Injected` | — |
| `heightmapTexture` | — |
| `humanScale` | — |
| `indirectScale` | — |
| `inertiaScale` | — |
| `inheritParticleColor_Injected` | — |
| `initializationTexture` | — |
| `isNetworkError` | — |
| `isParticleChanged` | — |
| `isRenderable` | — |
| `isStreamedSceneAssetBundle` | — |
| `isUseVertexToParticleDeformMethod` | — |
| `isolatedParticleCountPerInstance` | — |
| `lengthScale` | — |
| `lightmapScaleOffset_Injected` | — |
| `linearGrayTexture` | — |
| `loadedMipmapLevel` | — |
| `loadingMipmapLevel` | — |
| `localRelativeWindScale` | — |
| `localScale_Injected` | — |
| `logBufferSize` | — |
| `lossyScale_Injected` | — |
| `m_changeRenderQueueFlag` | — |
| `m_panelInFrontRenderQueue` | — |
| `maskMapTexture` | — |
| `massScale` | — |
| `masterTextureLimit` | — |
| `maxActivateParticlesRatio` | — |
| `maxParticleBounds_Injected` | — |
| `maxParticleSize` | — |
| `maxParticlesInstanceCountInScene` | — |
| `maxParticles_Injected` | — |
| `maxUsedMemory` | — |
| `maxVelocityScale` | — |
| `maximumParticleDeltaTime` | — |
| `memorylessMode` | — |
| `meshRenderer_Injected` | — |
| `minParticleBounds_Injected` | — |
| `minParticleSize` | — |
| `minimumMipmapLevel` | — |
| `mipMapBias` | — |
| `mipPreloadedTextureCount` | — |
| `mipmapCount` | — |
| `mirrorSourceCloth` | — |
| `morphingWeightScale` | — |
| `motionConstraintScale` | — |
| `motionForceScale` | — |
| `motionInnerRadiusScale` | — |
| `motionRadiusScaler` | — |
| `movieTexture` | — |
| `multiLayerMovementBoundScale` | — |
| `multiplyColliderForceByParticleSize_Injected` | — |
| `multiplyColliderForceByParticleSpeed_Injected` | — |
| `multiplyDragByParticleSize` | — |
| `multiplyDragByParticleSize_Injected` | — |
| `multiplyDragByParticleVelocity` | — |
| `multiplyDragByParticleVelocity_Injected` | — |
| `newFileCacheSize` | — |
| `nonStreamingTextureCount` | — |
| `nonStreamingTextureMemory` | — |
| `normalMapTexture` | — |
| `normalScale` | — |
| `normalTexture` | — |
| `normalmapTexture` | — |
| `occlusionMaskScale` | — |
| `octaveScale_Injected` | — |
| `particleBendingStiffnessScales` | — |
| `particleConnectedSubsets` | — |
| `particleCount` | — |
| `particleCountPerInstance` | — |
| `particleCustomStiffnessScales` | — |
| `particleHorizontalStiffnessScales` | — |
| `particleIndices` | — |
| `particleNormals` | — |
| `particlePropertyManual_Injected` | — |
| `particlePropertyRunTime_Injected` | — |
| `particleQuadrangleConnectedSubsets` | — |
| `particleQuadrangleIndices` | — |
| `particleRaycastBudget` | — |
| `particleRemainTriangleConnectedSubsets` | — |
| `particleRemainTriangleIndices` | — |
| `particleShearingStiffnessScales` | — |
| `particleTriangleCount` | — |
| `particleVerticalStiffnessScales` | — |
| `particles` | — |
| `particlesCount` | — |
| `particlesInstanceCountScale` | — |
| `physicsClothCount` | — |
| `physicsParticleNum` | — |
| `physicsParticles` | — |
| `prevParticleCount` | — |
| `quadScale_Injected` | — |
| `quality` | — |
| `qualityMode` | — |
| `quality_Injected` | — |
| `radiusScale` | — |
| `radiusScale_Injected` | — |
| `rawRenderQueue` | — |
| `realtimeLightmapScaleOffset_Injected` | — |
| `realtimeTexture` | — |
| `redTexture` | — |
| `relativeWindScale` | — |
| `renderMode` | — |
| `renderOrder` | — |
| `renderPipeSettingsPath` | — |
| `renderQueue` | — |
| `renderScale` | — |
| `renderViewportScaleInternal` | — |
| `renderedFrameCount` | — |
| `rendererParticles` | — |
| `rendererPriority` | — |
| `renderingLayerMask` | — |
| `renderingPath` | — |
| `requestedMipmapLevel` | — |
| `resolutionScalingFixedDPIFactor` | — |
| `ringBufferLoopRange_Injected` | — |
| `ringBufferMode_Injected` | — |
| `s_maxRenderQueueBound` | — |
| `scale` | — |
| `scaleAtRest_Injected` | — |
| `scaleFactor` | — |
| `scaleOfAllRenderTargets` | — |
| `scaleOfAllViewports` | — |
| `scaleOffset_Injected` | — |
| `scale_Injected` | — |
| `scaledMultiplier_Injected` | — |
| `scaledPixelHeight` | — |
| `scaledPixelWidth` | — |
| `scalingAxis` | — |
| `scalingMode_Injected` | — |
| `seperationDistanceScaler` | — |
| `seperationRadiusScaler` | — |
| `simulateCloth` | — |
| `simulateWeightScaler` | — |
| `singlePassRenderingDisabled` | — |
| `skinnedMeshRenderer_Injected` | — |
| `sleepThresholdScale` | — |
| `smoothVelocityVariantScaleBias_Injected` | — |
| `softParticles` | — |
| `solverFrequency` | — |
| `solverIterations` | — |
| `solverVelocityIterations` | — |
| `solverWorkerThreadsRemain` | — |
| `sphereColliderInConeCache` | — |
| `sphereCollidersRuntimeCache` | — |
| `spriteAtlasTextureScale` | — |
| `spriteRenderer_Injected` | — |
| `stereoRenderingMode` | — |
| `stereoscopicBackbuffer` | — |
| `stiffnessCompressionLimit` | — |
| `streamAudio` | — |
| `streamingAssetsPath` | — |
| `streamingMipmapBias` | — |
| `streamingMipmapUploadCount` | — |
| `streamingMipmaps` | — |
| `streamingMipmapsActive` | — |
| `streamingMipmapsAddAllCameras` | — |
| `streamingMipmapsMaxFileIORequests` | — |
| `streamingMipmapsMaxLevelReduction` | — |
| `streamingMipmapsMemoryBudget` | — |
| `streamingMipmapsPriority` | — |
| `streamingMipmapsRenderersPerFrame` | — |
| `streamingRendererCount` | — |
| `streamingTextureCount` | — |
| `streamingTextureDiscardUnusedMips` | — |
| `streamingTextureForceLoadAll` | — |
| `streamingTextureLoadingCount` | — |
| `streamingTexturePendingLoadCount` | — |
| `surfacePenetrationScale` | — |
| `surfaceRadiusScale` | — |
| `systemCopyBuffer` | — |
| `targetMaterialRenderer` | — |
| `targetTexture` | — |
| `targetTextureMemory` | — |
| `temporaryCachePath` | — |
| `terrainBoundsScaleOverwrite` | — |
| `terrainColliderSizeScale` | — |
| `terrainStaticFrictionScale` | — |
| `tetherConstraintScale` | — |
| `tetherConstraintScaleVelocityRange_Injected` | — |
| `tetherScaleChangeRate` | — |
| `tetheringScale` | — |
| `texture` | — |
| `textureAlphaAffectsParticles_Injected` | — |
| `textureBilinearFiltering_Injected` | — |
| `textureClipChannel_Injected` | — |
| `textureClipThreshold_Injected` | — |
| `textureColorAffectsParticles_Injected` | — |
| `textureHDRDecodeValues_Injected` | — |
| `textureMode` | — |
| `textureMode_Injected` | — |
| `textureUVChannel_Injected` | — |
| `texture_Injected` | — |
| `timeScale` | — |
| `totalTextureMemory` | — |
| `triangleExtendedScaleThreshold` | — |
| `turbulenceWavesConfigCount` | — |
| `unilateralStiffnessScale` | — |
| `unscaledDeltaTime` | — |
| `unscaledTime` | — |
| `unscaledTimeAsDouble` | — |
| `updateBuffer` | — |
| `updateParticlesByInterpolation` | — |
| `uploadCloth` | — |
| `uploadedBytes` | — |
| `useAdditionalSolver` | — |
| `useClothSkinning` | — |
| `useDynamicScale` | — |
| `useGeometryJobUpload` | — |
| `useJitteredProjectionMatrixForTransparentRendering` | — |
| `useMipMap` | — |
| `usePBufferEGL` | — |
| `useParticleColor_Injected` | — |
| `useParticlesPropertyData` | — |
| `useRootBoneScale` | — |
| `useScriptableRenderPipelineBatching` | — |
| `useUnscaledTime_Injected` | — |
| `useVirtualParticles` | — |
| `usedHeapSizeLong` | — |
| `velocityScale` | — |
| `vertexBufferCount` | — |
| `vertexToParticleMappings` | — |
| `whiteTexture` | — |
| `widthScaleFactor` | — |
| `windForceScale` | — |
| `windInAdditionalSolver` | — |
| `windLocalSpaceScaleNegXYZ_Injected` | — |
| `windLocalSpaceScalePosXYZ_Injected` | — |
| `windScaler` | — |
| `worldAccelerationFineScale_Injected` | — |
| `worldAccelerationScale` | — |
| `worldVelocityFineScale_Injected` | — |
| `worldVelocityScale` | — |
