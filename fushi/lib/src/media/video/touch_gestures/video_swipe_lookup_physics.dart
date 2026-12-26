export 'package:fushi/src/media/touch_gestures/swipe_lookup_physics.dart'
    show
        SwipeLookupCueMeta,
        SwipeLookupEdgeTransition,
        SwipeLookupPhysics,
        SwipeLookupSettings,
        SwipeLookupStepResult,
        nextLookupableCueIndex,
        prevLookupableCueIndex,
        resolveInitialSwipeLookupCueIndex,
        resolveSwipeLookupEdgeTransition;

import 'package:fushi/src/media/touch_gestures/swipe_lookup_physics.dart';

/// Backwards-compatible aliases pointing to the neutral shared core.
typedef VideoSwipeLookupSettings = SwipeLookupSettings;
typedef VideoSwipeLookupStepResult = SwipeLookupStepResult;
typedef VideoSwipeLookupPhysics = SwipeLookupPhysics;
