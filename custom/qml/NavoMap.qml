import QtQuick
import QtPositioning
import QtLocation
import QtQuick.Controls
import QtQuick.Layouts
import QtCore
import "NavoVisualPosition.js" as VisualPosition

import QGroundControl
import QGroundControl.Controllers
import QGroundControl.FlightMap

Item {
    id: root
    objectName:"navoMap"

    property var vehicle: QGroundControl.multiVehicleManager.activeVehicle
    // Only the marker uses these coordinates; every controller keeps vehicle.coordinate.
    property bool positionFresh: false
    property real positionAccuracyM: NaN
    property var visualPosition: VisualPosition.reset()
    property real displayLatitude: NaN
    property real displayLongitude: NaN
    readonly property var displayCoordinate: QtPositioning.coordinate(displayLatitude, displayLongitude)
    property bool visualAnimationEnabled: false
    Behavior on displayLatitude { enabled: root.visualAnimationEnabled && root.positionFresh; NumberAnimation { duration: 250 } }
    Behavior on displayLongitude { enabled: root.visualAnimationEnabled && root.positionFresh; NumberAnimation { duration: 250 } }
    function updateVisualPosition() {
        if (recordedReplay || replayPreview || !positionFresh || !vehicle || !vehicle.coordinate || !vehicle.coordinate.isValid) return
        var c=vehicle.coordinate, now=Date.now()
        var snap=!isFinite(visualPosition.lat) || now-visualPosition.at>3000
        var speed=vehicle.groundSpeed ? Number(vehicle.groundSpeed.rawValue) : NaN
        visualPosition=VisualPosition.update(visualPosition,c.latitude,c.longitude,speed,positionAccuracyM,now)
        visualAnimationEnabled=!snap && Math.abs(visualPosition.lon-displayLongitude)<180
        displayLatitude=visualPosition.lat; displayLongitude=visualPosition.lon
    }
    function resetVisualPosition() {
        visualAnimationEnabled=false
        visualPosition=VisualPosition.reset()
        displayLatitude=NaN; displayLongitude=NaN
        updateVisualPosition()
    }
    onPositionFreshChanged: {
        if (positionFresh) { visualPosition=VisualPosition.reset(); updateVisualPosition() }
        else { visualAnimationEnabled=false; visualPosition=VisualPosition.reset() }
    }
    Connections {
        target: root.vehicle
        function onCoordinateChanged() { root.updateVisualPosition() }
    }
    property var planController
    signal waypointNameChanged(int sequence, string name)
    property var waypointNames: ({})
    property var fishModel
    property bool recordedReplay: false
    onRecordedReplayChanged: { resetVisualPosition(); if(recordedReplay) { cancelAreaDrawing(); baitPointPickMode=false; fishingSaveDialog.close(); renameDialog.close() } }
    property var fishingSpotsModel
    property var bathymetryCells: []
    property var nativeSurfaceMesh: ({})
    property var nativeSurfaceBridge: null
    // Experimental Kogger isobaths are computed only for the live native Dataset.
    readonly property bool nativeIsobathsEnabled: !!nativeSurfaceBridge && !!nativeSurfaceBridge.isobathsEnabled
    readonly property bool nativeIsobathsAvailable: !!nativeSurfaceBridge && !recordedReplay && !replayPreview
    readonly property bool nativeSurfaceReady: !!nativeSurfaceMesh && nativeSurfaceMesh.version===1 && !!nativeSurfaceMesh.indices && nativeSurfaceMesh.indices.length>=3 && nativeSurfaceMesh.indices.length<=49152 && !!nativeSurfaceMesh.vertices && nativeSurfaceMesh.vertices.length<=8192
    property bool replayPreview: false
    property var replayTrack: []
    property var replayCursorCoordinate: QtPositioning.coordinate()
    property int replayCursorColumn: 0
    property bool routeActive: false
    property var routeStops: []
    property bool routeReturnsHome: true
    Settings {
        id:layerSettings; category:"NavoMapLayers"
        property bool trackVisible:true
        property bool plannedVisible:true
        property bool fishVisible:true
    }
    function followReplay() {
        if (!replayPreview) return
        var selection = replayCursorCoordinate && replayCursorCoordinate.isValid
            ? replayCursorCoordinate
            : (replayTrack.length ? replayTrack[replayTrack.length-1] : QtPositioning.coordinate())
        if (!selection.isValid) return
        if (!initialCenterApplied || autoFollowBoat) {
            liveMap.center = selection
            if (!initialCenterApplied) liveMap.zoomLevel = lakeZoomLevel
            initialCenterApplied = true
        }
    }
    onReplayTrackChanged: followReplay()
    onReplayCursorCoordinateChanged: followReplay()
    onReplayPreviewChanged: { resetVisualPosition(); initialCenterApplied=false; if(replayPreview) followReplay(); else centerOnBoatOnce() }
    property bool bathymetryHDEnabled: false
    property var baitingController
    property var areaScanController
    property real savedDepthM: NaN
    property real savedWaterTempC: NaN
    property bool maximized: false
    property int lakeZoomLevel: 17
    property bool initialCenterApplied: false
    property bool autoFollowBoat: true
    property bool autoZoomEnabled: true
    property real followMargin: 0.15
    readonly property var baitTargetCoordinate: baitingController && baitingController.targetWaypoint && baitingController.targetWaypoint.coordinate ? baitingController.targetWaypoint.coordinate : QtPositioning.coordinate()
    readonly property bool baitTargetValid: baitTargetCoordinate && baitTargetCoordinate.isValid
    property bool headingUp: false
    property bool rulerMode: false
    property bool mapLayerMenuOpen: false
    // Controls stay out of the satellite image until the finger touches the
    // 28px edge strip or a pointer hovers there. Each side hides independently.
    property bool mapLeftControlsVisible: false
    property bool mapRightControlsVisible: false
    function revealMapLeftControls() {
        mapLeftControlsVisible = true
        mapLeftHideTimer.restart()
    }
    function revealMapRightControls() {
        mapRightControlsVisible = true
        mapRightHideTimer.restart()
    }
    Timer {
        id: mapLeftHideTimer
        interval: 1000
        repeat: false
        onTriggered: {
            if (mapLeftEdge.containsMouse || mapLeftButtonsHover.hovered || layersPopup.visible
                    || (root.activeHelpButton && root.activeHelpButton.down
                        && root.activeHelpButton.parent === mapControls)) restart()
            else root.mapLeftControlsVisible = false
        }
    }
    Timer {
        id: mapRightHideTimer
        interval: 1000
        repeat: false
        onTriggered: {
            if (mapRightEdge.containsMouse || mapRightButtonsHover.hovered
                    || (root.activeHelpButton && root.activeHelpButton.down
                        && root.activeHelpButton.parent === rightMapControls)) restart()
            else root.mapRightControlsVisible = false
        }
    }
    property bool showStatusHint: true
    property var rulerPoints: []
    // Inject the same GNSS-first visual heading used by Dashboard, including
    // in Heading Up and Area Scan. Default remains compatible with standalone maps.
    property bool headingOverrideEnabled: false
    property real headingOverrideDeg: NaN
    readonly property real boatHeadingDeg: headingOverrideEnabled ? headingOverrideDeg
        : (vehicle && vehicle.heading && isFinite(Number(vehicle.heading.rawValue)) ? Number(vehicle.heading.rawValue) : NaN)
    property bool operatorLocationEnabled: true
    readonly property var operatorCoordinate: QGroundControl.qgcPositionManger && QGroundControl.qgcPositionManger.gcsPosition && QGroundControl.qgcPositionManger.gcsPosition.isValid ? QGroundControl.qgcPositionManger.gcsPosition : operatorPositionSource.position.coordinate
    readonly property bool operatorLocationValid: operatorCoordinate && operatorCoordinate.isValid

    signal offlineMapsRequested(var region)
    property bool offlinePickMode:false
    property var offlinePickCorners:[]
    function beginOfflinePick(){
        if(recordedReplay)return false
        cancelAreaDrawing();baitPointPickMode=false;rulerMode=false
        offlinePickCorners=[];offlinePickMode=true;autoFollowBoat=false
        return true
    }
    function finishOfflinePick(){
        if(offlinePickCorners.length!==2)return
        var a=offlinePickCorners[0],b=offlinePickCorners[1]
        var region={west:Math.min(a.longitude,b.longitude),east:Math.max(a.longitude,b.longitude),south:Math.min(a.latitude,b.latitude),north:Math.max(a.latitude,b.latitude),zoom:liveMap.zoomLevel,mapType:liveMap.activeMapType.name}
        if(!isFinite(region.west) || !isFinite(region.east) || !isFinite(region.north) || !isFinite(region.south) || region.east-region.west<0.00001 || region.east-region.west>180 || region.north-region.south<0.00001 || region.south< -85 || region.north>85)return
        offlinePickMode=false;offlinePickCorners=[]
        offlineMapsRequested(region)
    }
    function offlineRegion() {
        var corners=[liveMap.toCoordinate(Qt.point(0,0),false),liveMap.toCoordinate(Qt.point(liveMap.width,0),false),liveMap.toCoordinate(Qt.point(0,liveMap.height),false),liveMap.toCoordinate(Qt.point(liveMap.width,liveMap.height),false)]
        var west=180,east=-180,north=-90,south=90
        for(var i=0;i<corners.length;i++){if(!corners[i].isValid)return ({});west=Math.min(west,corners[i].longitude);east=Math.max(east,corners[i].longitude);north=Math.max(north,corners[i].latitude);south=Math.min(south,corners[i].latitude)}
        if(east-west>180)return ({})
        return {west:west,east:east,north:north,south:south,zoom:liveMap.zoomLevel,mapType:liveMap.activeMapType.name}
    }
    function showOfflineRegion(region) {
        if(!region || !isFinite(region.west) || !isFinite(region.east))return
        autoFollowBoat=false;initialCenterApplied=true
        liveMap.center=QtPositioning.coordinate((region.north+region.south)/2,(region.west+region.east)/2)
        liveMap.zoomLevel=region.zoom
    }
    signal navigateRequested(var coordinate)
    signal savePointRequested(var coordinate)
    signal saveNamedPointRequested(var coordinate, string name, string markerColor)
    property var pendingFishingCoordinate: null
    property string pendingFishingColor: "#31d67b"
    signal areaRectangleRequested(var cornerA, var cornerB)
    signal areaPolygonRequested(var polygon)
    signal baitingWaypointSelected(var waypoint)
    signal baitPointPicked(var coordinate)
    signal maximizeRequested()
    property bool spotActionsAllowed: true
    signal fishingSpotActionRequested(var spot, string action, int hopper, real scanSizeM)
    signal fishingSpotRenameRequested(var spot)
    signal fishingSpotsRequested(var spot)

    property string areaDrawMode: "none"
    property bool baitPointPickMode: false
    property var areaDraftPoints: []
    property var lastAreaOutline: []
    property int areaDrawingGeneration: 0
    onAreaDrawingGenerationChanged: { cancelAreaDrawing(); baitPointPickMode=false }
    property int rectangleDragCorner: -1

    function beginAreaRectangle() {
        if(recordedReplay) return false
        areaDraftPoints=[]
        areaDrawMode="rectangle"
        if(vehicle && vehicle.coordinate && vehicle.coordinate.isValid) liveMap.center=vehicle.coordinate
    }
    function beginAreaPolygon() {
        if(recordedReplay) return false
        areaDraftPoints=[]
        areaDrawMode="polygon"
        if(vehicle && vehicle.coordinate && vehicle.coordinate.isValid) liveMap.center=vehicle.coordinate
    }
    function undoAreaPoint() { if(areaDraftPoints.length===0)return; var pts=areaDraftPoints.slice(0); pts.pop(); areaDraftPoints=pts; rectangleDragCorner=-1 }
    function rectangleDimensionsText() {
        if(areaDrawMode!=="rectangle" || areaDraftPoints.length!==2) return ""
        var a=areaDraftPoints[0], b=areaDraftPoints[1]
        var widthM=QtPositioning.coordinate(a.latitude,a.longitude).distanceTo(QtPositioning.coordinate(a.latitude,b.longitude))
        var heightM=QtPositioning.coordinate(a.latitude,a.longitude).distanceTo(QtPositioning.coordinate(b.latitude,a.longitude))
        return Math.round(widthM)+" × "+Math.round(heightM)+" m"
    }
    function nearestRectangleCorner(c) {
        if(!c || !c.isValid || areaDraftPoints.length!==2) return -1
        return c.distanceTo(areaDraftPoints[0]) <= c.distanceTo(areaDraftPoints[1]) ? 0 : 1
    }
    function updateRectangleCorner(index,c) {
        if(index<0 || index>1 || !c || !c.isValid || areaDraftPoints.length!==2) return
        var pts=areaDraftPoints.slice(0); pts[index]=c; areaDraftPoints=pts
    }
    function clearAreaDrawing() { areaDraftPoints=[]; lastAreaOutline=[]; areaDrawMode="none"; rectangleDragCorner=-1 }
    function cancelAreaDrawing() { clearAreaDrawing() }
    function centerHome() {
        if (vehicle && vehicle.homePosition && vehicle.homePosition.isValid) {
            liveMap.center = vehicle.homePosition
            liveMap.zoomLevel = Math.max(liveMap.zoomLevel, lakeZoomLevel)
            return true
        }
        return false
    }
    function followBoat() {
        if (replayPreview) { autoFollowBoat=true; followReplay(); return }
        if (!vehicle || !vehicle.coordinate || !vehicle.coordinate.isValid) return
        pendingMissionFit=false
        autoFollowBoat = true
        liveMap.center = vehicle.coordinate
        adjustBoatFraming()
    }
    function adjustBoatFraming() {
        if (replayPreview || !autoFollowBoat || !autoZoomEnabled || !vehicle || !vehicle.coordinate || !vehicle.coordinate.isValid || liveMap.width < 100 || liveMap.height < 100) return
        var boatPoint = liveMap.fromCoordinate(vehicle.coordinate, false)
        if (!isFinite(boatPoint.x) || !isFinite(boatPoint.y)) return
        var m = followMargin
        if (boatPoint.x < liveMap.width*m || boatPoint.x > liveMap.width*(1-m) || boatPoint.y < liveMap.height*m || boatPoint.y > liveMap.height*(1-m)) {
            liveMap.center = vehicle.coordinate
            if (liveMap.zoomLevel > 3) liveMap.zoomLevel = Math.max(3,liveMap.zoomLevel-0.5)
        }
    }
    // Frame only this mission, excluding unrelated lake markers and sonar history.
    function missionCoordinates() {
        if(recordedReplay) return []
        var points=[]
        function append(c) {
            if(c && typeof c.latitude==="number" && typeof c.longitude==="number" &&
               isFinite(c.latitude) && isFinite(c.longitude) && Math.abs(c.latitude)<=90 && Math.abs(c.longitude)<=180)
                points.push(QtPositioning.coordinate(c.latitude,c.longitude))
        }
        if(routeStops.length) {
            for(var i=0;i<routeStops.length;i++) append(routeStops[i])
        } else if(areaScanController && areaScanController.generatedPoints) {
            for(var j=0;j<areaScanController.generatedPoints.length;j++) append(areaScanController.generatedPoints[j])
        }
        if(!points.length) return []
        if(vehicle) {
            append(vehicle.coordinate)
            if(routeReturnsHome) append(vehicle.homePosition)
        }
        return points
    }
    readonly property bool canFitMission: missionCoordinates().length>0
    property bool pendingMissionFit: false
    function fitMission() {
        var points=missionCoordinates()
        if(!points.length) {pendingMissionFit=false;return false}
        if(!liveMap.mapReady || liveMap.width<100 || liveMap.height<100) {pendingMissionFit=true;return false}
        pendingMissionFit=false
        initialCenterApplied=true
        autoFollowBoat=false
        headingUp=false
        // Give coincident/single destinations a local viewport rather than a world view.
        var region=QtPositioning.rectangle(points)
        if(region.width<0.00001 && region.height<0.00001) {
            points.push(points[0].atDistanceAndAzimuth(40,0))
            points.push(points[0].atDistanceAndAzimuth(40,180))
            points.push(points[0].atDistanceAndAzimuth(40,90))
            points.push(points[0].atDistanceAndAzimuth(40,270))
            region=QtPositioning.rectangle(points)
        }
        liveMap.visibleRegion=region
        // Extra room for marker labels and the map controls, in both orientations.
        liveMap.zoomLevel=Math.max(liveMap.minimumZoomLevel,liveMap.zoomLevel-1)
        layerSettings.plannedVisible=true
        return true
    }
    onRouteActiveChanged:if(routeActive)Qt.callLater(fitMission)
    function resetView() {
        followBoat()
        liveMap.zoomLevel=Math.max(liveMap.zoomLevel,lakeZoomLevel)
        headingUp=false
        rulerMode=false; rulerPoints=[]
    }
    function toggleRuler() { rulerMode=!rulerMode; rulerPoints=[]; mapLayerMenuOpen=false }
    function toggleMapLayer() { bathymetryHDEnabled=!bathymetryHDEnabled; mapLayerMenuOpen=false }
    function operatorBoatDistanceText() {
        if(!operatorLocationValid || !vehicle || !vehicle.coordinate || !vehicle.coordinate.isValid) return "--"
        var d=operatorCoordinate.distanceTo(vehicle.coordinate)
        return d>=1000 ? (d/1000).toFixed(2)+" km" : Math.round(d)+" m"
    }
    function rulerDistanceText() {
        if(rulerPoints.length<2) return "Atinge două puncte"
        var d=rulerPoints[0].distanceTo(rulerPoints[1])
        return d>=1000 ? (d/1000).toFixed(2)+" km" : Math.round(d)+" m"
    }
    function finishAreaDrawing() {
        if(recordedReplay) return false
        if(areaDrawMode==="rectangle" && areaDraftPoints.length===2)
            areaRectangleRequested(areaDraftPoints[0],areaDraftPoints[1])
        else if(areaDrawMode==="polygon" && areaDraftPoints.length>=3)
            areaPolygonRequested(areaDraftPoints.slice(0))
        else return false
        // Preserve the selected boundary as a preview after drawing ends.
        // Generated scan lanes are rendered by NavoAreaScanOverlay.
        var outline=areaDraftPoints.slice(0)
        if(areaDrawMode==="rectangle" && outline.length===2) {
            var a=outline[0], b=outline[1]
            lastAreaOutline=[a,QtPositioning.coordinate(a.latitude,b.longitude),b,QtPositioning.coordinate(b.latitude,a.longitude),a]
        } else if(areaDrawMode==="polygon" && outline.length>=3) {
            lastAreaOutline=outline
            lastAreaOutline.push(outline[0])
        }
        areaDrawMode="none"
        areaDraftPoints=[]
        return true
    }

    PositionSource {
        id: operatorPositionSource
        active: root.operatorLocationEnabled
        updateInterval: 2000
    }

    FlightMap {
        id: liveMap
        objectName:"navoLiveMap"
        anchors.fill: parent
        bearing: !root.recordedReplay && root.headingUp && isFinite(root.boatHeadingDeg) ? root.boatHeadingDeg : 0
        onMapReadyChanged:if(mapReady && root.pendingMissionFit)Qt.callLater(root.fitMission)
        Behavior on bearing { NumberAnimation { duration: 250 } }
    }


    MapQuickItem {
        id: operatorMarker
        parent: liveMap
        visible: !root.recordedReplay && root.operatorLocationEnabled && root.operatorLocationValid
        coordinate: visible ? root.operatorCoordinate : QtPositioning.coordinate()
        anchorPoint.x: 26; anchorPoint.y: 26
        z: 10000
        sourceItem: Item {
            width:52; height:52
            // Opaque NAVO G20 marker deliberately covers the built-in QGC GCS logo at the same GPS coordinate.
            Rectangle { anchors.centerIn:parent; width:46; height:46; radius:23; color:"#071827"; border.color:"#26c6da"; border.width:3 }
            Rectangle { anchors.centerIn:parent; width:26; height:18; radius:4; color:"#263844"; border.color:"#d9ff19"; border.width:2
                Rectangle { width:5; height:5; radius:2.5; color:"#26c6da"; anchors.left:parent.left; anchors.leftMargin:5; anchors.verticalCenter:parent.verticalCenter }
                Rectangle { width:5; height:5; radius:2.5; color:"#26c6da"; anchors.right:parent.right; anchors.rightMargin:5; anchors.verticalCenter:parent.verticalCenter }
            }
            Rectangle { width:3; height:10; color:"#d9ff19"; anchors.horizontalCenter:parent.horizontalCenter; anchors.bottom:parent.verticalCenter; anchors.bottomMargin:8 }
        }
        Component.onCompleted: liveMap.addMapItem(this)
        Component.onDestruction: liveMap.removeMapItem(this)
    }

    MapPolyline {
        id: operatorBoatLine
        parent: liveMap
        visible: operatorMarker.visible && navoBoatMarker.visible
        path: visible ? [root.operatorCoordinate, root.displayCoordinate] : []
        line.width: 2
        line.color: "#26c6da"
        Component.onCompleted: liveMap.addMapItem(this)
        Component.onDestruction: liveMap.removeMapItem(this)
    }

    MapPolyline {
        id: baitTargetLine
        parent: liveMap
        visible: !root.recordedReplay && root.baitTargetValid && !!root.vehicle && !!root.vehicle.coordinate && root.vehicle.coordinate.isValid
        path: visible ? [root.vehicle.coordinate, root.baitTargetCoordinate] : []
        line.width: 3
        line.color: "#ffd34e"
        z: 840
        Component.onCompleted: liveMap.addMapItem(this)
        Component.onDestruction: liveMap.removeMapItem(this)
    }
    MapCircle {
        id: gpsPrecisionCircle
        parent: liveMap
        visible: !root.recordedReplay && !root.replayPreview && root.positionFresh
                 && root.vehicle && root.vehicle.coordinate && root.vehicle.coordinate.isValid
                 && isFinite(root.positionAccuracyM) && root.positionAccuracyM>0
        // Centred on raw GPS, not a smoothed point: this is reported GPS1 accuracy.
        center: visible ? root.vehicle.coordinate : QtPositioning.coordinate()
        radius: visible ? root.positionAccuracyM : 0
        color: "#1226c6da"
        border.color: "#6026c6da"; border.width: 1
        z: 90
        Component.onCompleted: liveMap.addMapItem(this)
        Component.onDestruction: liveMap.removeMapItem(this)
    }
    MapQuickItem {
        id: navoBoatMarker
        parent: liveMap
        visible: !root.recordedReplay && !root.replayPreview && root.displayCoordinate.isValid
        coordinate: root.displayCoordinate
        anchorPoint.x: 24; anchorPoint.y: 42
        z: 100
        sourceItem: Item {
            width:48; height:84
            rotation: isFinite(root.boatHeadingDeg) ? root.boatHeadingDeg - liveMap.bearing : 0
            opacity: root.positionFresh && isFinite(root.boatHeadingDeg) ? 1 : 0.45
            Behavior on rotation { RotationAnimation { duration:240; direction:RotationAnimation.Shortest } }
            NavoBoatVisual { anchors.fill: parent }
            // With no confirmed dual-antenna yaw, the boat marker must not
            // silently imply NORTH merely because invalid rotation is 0.
            Label {
                objectName: "navoHeadingUnavailableMarker"
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.verticalCenter: parent.verticalCenter
                visible: root.positionFresh && !isFinite(root.boatHeadingDeg)
                text: "?"
                font.pixelSize: 24; font.bold: true
                color: "#ffe28d"
                rotation: -parent.rotation
            }
            Label {
                anchors.top: parent.bottom; anchors.horizontalCenter: parent.horizontalCenter
                visible: !root.positionFresh || !isFinite(root.boatHeadingDeg)
                text: !root.positionFresh ? "GPS vechi" : "HEADING --"
                color: "#ffd166"; font.pixelSize: 10
                rotation: -parent.rotation
            }
        }
        Component.onCompleted: liveMap.addMapItem(this)
        Component.onDestruction: liveMap.removeMapItem(this)
    }

    MapPolyline {
        id:rulerLine; parent:liveMap; visible:root.rulerPoints.length>1; path:root.rulerPoints; line.width:3; line.color:"#ffc857"
        Component.onCompleted:liveMap.addMapItem(this); Component.onDestruction:liveMap.removeMapItem(this)
    }
    MapPolyline {
        parent: liveMap
        objectName: "navoIndexedKlfGpsRoute"
        visible: root.replayPreview && layerSettings.trackVisible && root.replayTrack.length > 1
        path: root.replayTrack
        line.width: 3; line.color: "#21b7ff"
        Component.onCompleted: liveMap.addMapItem(this)
        Component.onDestruction: liveMap.removeMapItem(this)
    }
    MapQuickItem {
        objectName: "navoIndexedKlfSelectedGps"
        parent: liveMap
        visible: root.replayPreview && root.replayCursorCoordinate &&
                 root.replayCursorCoordinate.isValid
        coordinate: visible ? root.replayCursorCoordinate : QtPositioning.coordinate()
        z: 950
        anchorPoint.x: 17; anchorPoint.y: 17
        sourceItem: Rectangle {
            width: 34; height: 34; radius: 17
            color: "#a10b2839"
            border.color: "#ffd34e"; border.width: 2
            Label {
                anchors.centerIn: parent
                text: "▶"; font.pixelSize: 15; color: "#ffd34e"
            }
            ToolTip.visible: selectedHover.hovered
            ToolTip.text: "Poziție GPS din KLF" +
                (root.replayCursorColumn > 0 ? " • cadru " + root.replayCursorColumn : "")
            HoverHandler { id: selectedHover }
        }
        Component.onCompleted: liveMap.addMapItem(this)
        Component.onDestruction: liveMap.removeMapItem(this)
    }
    MapPolyline {
        id:plannedRoute; parent:liveMap
        visible:layerSettings.plannedVisible && !root.recordedReplay && root.routeStops.length>0
        path: {
            var points=[]
            if(root.vehicle && root.vehicle.coordinate && root.vehicle.coordinate.isValid) points.push(root.vehicle.coordinate)
            for(var i=0;i<root.routeStops.length;i++) points.push(QtPositioning.coordinate(root.routeStops[i].latitude,root.routeStops[i].longitude))
            if(root.routeReturnsHome && root.vehicle && root.vehicle.homePosition && root.vehicle.homePosition.isValid)points.push(root.vehicle.homePosition)
            return points
        }
        line.width:3; line.color:"#b28bff"
        Component.onCompleted:liveMap.addMapItem(this)
        Component.onDestruction:liveMap.removeMapItem(this)
    }
    Repeater {
        model:!root.recordedReplay ? root.routeStops : []
        delegate:MapQuickItem {
            required property var modelData
            required property int index
            visible:layerSettings.plannedVisible
            coordinate:QtPositioning.coordinate(modelData.latitude,modelData.longitude)
            anchorPoint.x:14; anchorPoint.y:14; z:900
            sourceItem:Rectangle { width:28;height:28;radius:14;color:"#302144";border.color:"#b28bff"
                Label{anchors.centerIn:parent;text:String(index+1);color:"white";font.bold:true} }
            Component.onCompleted:{parent=liveMap;liveMap.addMapItem(this)}
            Component.onDestruction:liveMap.removeMapItem(this)
        }
    }
    NavoActualTrack { id: actualTrack; showTrack:layerSettings.trackVisible; map: liveMap; vehicle: root.recordedReplay ? null : root.vehicle; taskActive: !root.recordedReplay && !!root.vehicle }
    NavoAreaScanOverlay { showLayer:layerSettings.plannedVisible; map: liveMap; areaScan: root.recordedReplay ? null : root.areaScanController }
    NavoFishOverlay { showLayer:layerSettings.fishVisible; map: liveMap; fishModel: root.recordedReplay ? null : root.fishModel }
    NavoNativeBathymetryOverlay {
        map: liveMap
        surface: root.nativeSurfaceMesh
        nativeBridge: root.nativeSurfaceBridge
        active: root.bathymetryHDEnabled && root.nativeSurfaceReady
    }
    NavoNativeIsobathsOverlay {
        map: liveMap
        geometry: root.nativeSurfaceBridge ? root.nativeSurfaceBridge.nativeIsobaths : ({})
        active: root.nativeIsobathsAvailable && root.nativeIsobathsEnabled &&
                root.bathymetryHDEnabled && root.nativeSurfaceReady
    }
    NavoBathymetryHDOverlay {
        map: liveMap
        cells: root.bathymetryCells
        enabled: root.bathymetryHDEnabled && !root.nativeSurfaceReady
        resolution: root.maximized ? 34 : 28
    }
    NavoBathymetryOverlay {
        id:savedPointsOverlay
        boatCoordinate:root.vehicle ? root.vehicle.coordinate : null
        actionsAllowed:root.spotActionsAllowed && !root.recordedReplay && !root.routeActive && !(root.baitingController && root.baitingController.enabled)
        onSpotActionRequested:function(spot,action,hopper,scanSizeM){if(!root.recordedReplay)root.fishingSpotActionRequested(spot,action,hopper,scanSizeM)}
        map: liveMap
        bathymetryCells: root.bathymetryCells
        showBathymetryCells: !root.bathymetryHDEnabled
        fishingSpotsModel: root.recordedReplay ? null : root.fishingSpotsModel
        onNavigateSpotRequested: function(spot) { root.navigateRequested(QtPositioning.coordinate(Number(spot.lat),Number(spot.lon))) }
        onBaitSpotRequested: function(spot) {
            if(root.routeActive || (root.baitingController && root.baitingController.enabled))return
            var c=QtPositioning.coordinate(Number(spot.lat),Number(spot.lon))
            var wp={coordinate:c,name:spot.name,sequenceNumber:0}
            if(root.baitingController) root.baitingController.targetWaypoint=wp
            root.baitingWaypointSelected(wp)
        }
        onRenameSpotRequested: function(spot) { root.fishingSpotRenameRequested(spot) }
        onOpenFishingSpotsRequested: function(spot) { root.fishingSpotsRequested(spot) }
    }

    NavoWaypointMapOverlay {
        navigationAllowed:!root.recordedReplay && !root.routeActive && !(root.baitingController && root.baitingController.enabled)
        map: liveMap
        missionController: !root.recordedReplay && root.planController ? root.planController.missionController : null
        vehicle: root.recordedReplay ? null : root.vehicle
        waypointNames: root.waypointNames
        savedDepthM: root.savedDepthM
        savedWaterTempC: root.savedWaterTempC
        onNavigationCommandSent: function(wp, accepted) {
            if (accepted && !root.routeActive && root.baitingController && !root.baitingController.enabled) root.baitingController.targetWaypoint = wp
        }
        onWaypointSelected: function(wp) {
            if(root.routeActive || (root.baitingController && root.baitingController.enabled))return
            if(root.baitingController) root.baitingController.targetWaypoint=wp
            root.baitingWaypointSelected(wp)
        }
        onEditRequested: function(wp) {
            renameDialog.sequence=wp.sequenceNumber
            waypointName.text=root.waypointNames[String(wp.sequenceNumber)] || "WP"+wp.sequenceNumber
            renameDialog.open()
        }
    }
    Dialog {
        id: renameDialog; parent: Overlay.overlay; anchors.centerIn: parent; modal: true
        property int sequence: -1
        title: "Nume waypoint"; standardButtons: Dialog.Save | Dialog.Cancel
        TextField { palette.text:"#0b1118"; palette.base:"#ffffff"; palette.placeholderText:"#5f6b76"; palette.highlight:"#21b7ff"; palette.highlightedText:"#ffffff"; id: waypointName; width: Math.min(300, root.width); placeholderText: "Lanseta verde" }
        onAccepted: if(sequence>0 && waypointName.text.trim().length) root.waypointNameChanged(sequence,waypointName.text.trim())
    }

    MapPolyline {
        id: areaCommittedOutline
        parent: liveMap
        line.width: 3
        line.color: "#21d4ff"
        path: root.lastAreaOutline
        visible: root.lastAreaOutline.length > 1
        Component.onCompleted: liveMap.addMapItem(this)
        Component.onDestruction: liveMap.removeMapItem(this)
    }

    MapPolyline {
        id: areaDraftOutline
        parent: liveMap
        line.width: 3
        line.color: "#21b7ff"
        path: {
            var pts = root.areaDraftPoints ? root.areaDraftPoints.slice(0) : []
            if (root.areaDrawMode === "rectangle" && pts.length === 2) {
                var a=pts[0], b=pts[1]
                return [a, QtPositioning.coordinate(a.latitude,b.longitude), b, QtPositioning.coordinate(b.latitude,a.longitude), a]
            }
            if (root.areaDrawMode === "polygon" && pts.length > 1) {
                if (pts.length >= 3) pts.push(pts[0])
                return pts
            }
            return pts
        }
        Component.onCompleted: liveMap.addMapItem(this)
        Component.onDestruction: liveMap.removeMapItem(this)
    }

    Repeater {
        model: root.areaDraftPoints
        delegate: MapQuickItem {
            required property var modelData
            Component.onCompleted: { parent = liveMap; liveMap.addMapItem(this) }
            Component.onDestruction: liveMap.removeMapItem(this)
            coordinate: modelData
            anchorPoint.x: 6; anchorPoint.y: 6
            sourceItem: Rectangle { width: 12; height: 12; radius: 6; color: "#26c6da"; border.color: "white" }
        }
    }
    MapPolyline {
        parent:liveMap
        visible:root.offlinePickMode && root.offlinePickCorners.length===2
        path:{
            if(root.offlinePickCorners.length!==2)return []
            var a=root.offlinePickCorners[0],b=root.offlinePickCorners[1]
            return [a,QtPositioning.coordinate(a.latitude,b.longitude),b,QtPositioning.coordinate(b.latitude,a.longitude),a]
        }
        line.width:4;line.color:"#ffcc33"
        Component.onCompleted:liveMap.addMapItem(this)
        Component.onDestruction:liveMap.removeMapItem(this)
    }
    MouseArea {
        anchors.fill:parent;z:100;enabled:root.offlinePickMode
        onClicked:function(mouse){
            var c=liveMap.toCoordinate(Qt.point(mouse.x,mouse.y),false)
            if(!c || !c.isValid)return
            var pts=root.offlinePickCorners.length===2 ? [] : root.offlinePickCorners.slice(0)
            pts.push(c);root.offlinePickCorners=pts
        }
    }
    Row {
        z:101;visible:root.offlinePickMode;spacing:8
        anchors.horizontalCenter:parent.horizontalCenter
        anchors.bottom:parent.bottom;anchors.bottomMargin:12
        Button { text:"ANULEAZĂ";onClicked:{root.offlinePickMode=false;root.offlinePickCorners=[]} }
        Button { text:root.offlinePickCorners.length===0?"COLȚ 1":root.offlinePickCorners.length===1?"COLȚ 2":"CONFIRMĂ ZONA";enabled:root.offlinePickCorners.length===2;onClicked:root.finishOfflinePick() }
    }
    MouseArea {
        anchors.fill: parent
        enabled: !root.offlinePickMode && !root.recordedReplay && root.areaDrawMode !== "none"
        acceptedButtons: Qt.LeftButton
        preventStealing: root.areaDrawMode === "rectangle" && root.areaDraftPoints.length === 2
        onPressed: function(mouse) {
            if(root.areaDrawMode!=="rectangle" || root.areaDraftPoints.length!==2) return
            var c=liveMap.toCoordinate(Qt.point(mouse.x,mouse.y),false)
            root.rectangleDragCorner=root.nearestRectangleCorner(c)
            root.updateRectangleCorner(root.rectangleDragCorner,c)
        }
        onPositionChanged: function(mouse) {
            if(root.areaDrawMode!=="rectangle" || root.rectangleDragCorner<0 || !pressed) return
            var c=liveMap.toCoordinate(Qt.point(mouse.x,mouse.y),false)
            root.updateRectangleCorner(root.rectangleDragCorner,c)
        }
        onReleased: root.rectangleDragCorner=-1
        onCanceled: root.rectangleDragCorner=-1
        onClicked: function(mouse) {
            var c=liveMap.toCoordinate(Qt.point(mouse.x,mouse.y),false)
            if(!c || !c.isValid)return
            var pts=root.areaDraftPoints.slice(0)
            if(root.areaDrawMode==="rectangle") {
                if(pts.length<2) {
                    pts.push(c)
                    root.areaDraftPoints=pts
                }
                // With two corners the rectangle stays editable. Tap/drag moves
                // the nearest diagonal corner; GATA is the only commit action.
            } else {
                pts.push(c);root.areaDraftPoints=pts
            }
        }
    }
    MouseArea {
        anchors.fill: parent
        enabled: !root.offlinePickMode && !root.recordedReplay && root.areaDrawMode === "none" && !root.baitPointPickMode && !root.rulerMode
        acceptedButtons: Qt.LeftButton
        onClicked:function(mouse){savedPointsOverlay.openSpotAtPosition(mouse.x,mouse.y)}
        onPressAndHold: function(mouse) {
            if(savedPointsOverlay.openSpotAtPosition(mouse.x,mouse.y))return
            var c=liveMap.toCoordinate(Qt.point(mouse.x,mouse.y),false)
            if(!c || !c.isValid)return
            root.pendingFishingCoordinate=c
            fishingName.text=""
            root.pendingFishingColor="#31d67b"
            fishingSaveDialog.open()
        }
    }
    MouseArea {
        anchors.fill:parent; z:20; enabled:!root.offlinePickMode && root.rulerMode && root.areaDrawMode==="none" && !root.baitPointPickMode
        onClicked:function(mouse){var c=liveMap.toCoordinate(Qt.point(mouse.x,mouse.y),false);if(!c||!c.isValid)return;var p=root.rulerPoints.slice(0);if(p.length>=2)p=[];p.push(c);root.rulerPoints=p}
    }
    MouseArea {
        anchors.fill: parent
        z: 40
        enabled: !root.offlinePickMode && !root.recordedReplay && root.baitPointPickMode && root.areaDrawMode === "none"
        acceptedButtons: Qt.LeftButton
        onClicked: function(mouse) {
            var c=liveMap.toCoordinate(Qt.point(mouse.x,mouse.y),false)
            if(!c || !c.isValid)return
            root.baitPointPickMode=false
            root.baitPointPicked(c)
        }
    }
    Rectangle {
        visible: root.baitPointPickMode
        z: 45
        anchors.left: parent.left; anchors.top: parent.top; anchors.margins: 10
        width: pickLabel.implicitWidth+22; height: 36; radius: 7
        color: "#071827dd"; border.color: "#26c6da"
        Label { id:pickLabel; anchors.centerIn:parent; text:"ATINGE HARTA PENTRU PUNCTUL DE NĂDIRE"; color:"white"; font.bold:true; font.pixelSize:11 }
    }
    Dialog {
        id: fishingSaveDialog;objectName:"newSpotDialog"; parent: Overlay.overlay; anchors.centerIn: parent; modal: true
        title: "Salvează punct de pescuit"; standardButtons: Dialog.Save | Dialog.Cancel
        Column {
            spacing: 8
            Label { text: "Nume punct (opțional)" }
            TextField { palette.text:"#0b1118"; palette.base:"#ffffff"; palette.placeholderText:"#5f6b76"; palette.highlight:"#21b7ff"; palette.highlightedText:"#ffffff"; id: fishingName; width: Math.min(300, root.width-40); placeholderText: "ex. Lanseta verde" }
            Label { text: "Culoare marker"; font.pixelSize: 11 }
            Row {
                spacing: 8
                Repeater {
                    model: ["#31d67b","#ef4444","#3b82f6","#facc15","#a855f7","#f97316"]
                    delegate: Rectangle {
                        required property var modelData
                        width:30; height:30; radius:15; color:modelData
                        border.color: root.pendingFishingColor===modelData ? "white" : "#607080"
                        border.width: root.pendingFishingColor===modelData ? 3 : 1
                        MouseArea { anchors.fill:parent; onClicked:root.pendingFishingColor=modelData }
                    }
                }
            }
            Label { text: root.pendingFishingCoordinate && root.pendingFishingCoordinate.isValid ? Number(root.pendingFishingCoordinate.latitude).toFixed(5)+", "+Number(root.pendingFishingCoordinate.longitude).toFixed(5) : ""; font.pixelSize: 11 }
        }
        onAccepted: if(root.pendingFishingCoordinate && root.pendingFishingCoordinate.isValid) root.saveNamedPointRequested(root.pendingFishingCoordinate,fishingName.text.trim(),root.pendingFishingColor)
    }

    // Each control owns its compact popup; no map-wide help banner.
    property var activeHelpButton: null
    Timer { id:toolHelpTimer;interval:1400;onTriggered:root.activeHelpButton=null }
    component HelpTool: Button {
        id: helpButton
        hoverEnabled:true
        onPressed: {
            root.activeHelpButton=helpButton
            toolHelpTimer.restart()
            if (helpButton.parent === mapControls) root.revealMapLeftControls()
            else if (helpButton.parent === rightMapControls) root.revealMapRightControls()
        }
        ToolTip {
            id: localHelp
            parent: helpButton
            visible: helpButton.visible && helpButton.enabled && helpButton.ToolTip.text.length>0
                     && (helpButton.hovered || root.activeHelpButton===helpButton)
            text: helpButton.ToolTip.text
            width: Math.min(220,helpLabel.implicitWidth+16)
            padding:8;margins:6
            x:(helpButton.width-width)/2;y:-height-6
            contentItem:Label { id:helpLabel;text:localHelp.text;color:"#eff9ff";font.pixelSize:11;wrapMode:Text.WordWrap }
            background:Rectangle { radius:6;color:"#102536";border.color:"#38badb" }
        }
    }
    Flow {
        width:parent.width-28
        anchors.left: parent.left; anchors.bottom: parent.bottom; anchors.leftMargin:14; anchors.bottomMargin:14; spacing:8
        visible: root.areaDrawMode!=="none"
        z: 3000
        component DrawingTool: HelpTool {
            property string caption: ""
            width:44;height:44
            hoverEnabled:true
            Accessible.name:caption + " • " + ToolTip.text
            background: Rectangle {
                radius:8
                color:parent.down ? "#e0164963" : "#d9071827"
                border.color:parent.enabled ? "#26c6da" : "#526471"
                border.width:1
            }
        }
        DrawingTool { caption:root.areaDrawMode==="rectangle" ? "Dreptunghi" : "Poligon";padding:2;enabled:false;ToolTip.text:(root.areaDrawMode==="rectangle"?"Dreptunghi ":"Poligon ")+root.areaDraftPoints.length+(root.areaDrawMode==="rectangle"?"/2":"");contentItem:Item { Image { anchors.centerIn:parent;width:24;height:24;opacity:parent.parent.enabled ? 1 : 0.45;source:root.areaDrawMode==="rectangle"?"qrc:/qml/NavoSmart/icons/rectangle.svg":"qrc:/qml/NavoSmart/icons/polygon.svg";fillMode:Image.PreserveAspectFit } } }
        DrawingTool { caption:"GATA";visible:root.areaDrawMode==="polygon" || root.areaDrawMode==="rectangle";padding:2;enabled:root.areaDrawMode==="rectangle"?root.areaDraftPoints.length===2:root.areaDraftPoints.length>=3;ToolTip.text:root.areaDrawMode==="rectangle"?"GATA • generează culoarele":"Finalizează poligonul";contentItem:Item { Image { anchors.centerIn:parent;width:24;height:24;opacity:parent.parent.enabled ? 1 : 0.45;source:"qrc:/qml/NavoSmart/icons/done.svg";fillMode:Image.PreserveAspectFit } }onClicked:root.finishAreaDrawing() }
        DrawingTool { caption:"Înapoi";padding:2;enabled:root.areaDraftPoints.length>0;ToolTip.text:"Șterge ultimul punct / segment";contentItem:Item { Image { anchors.centerIn:parent;width:24;height:24;opacity:parent.parent.enabled ? 1 : 0.45;source:"qrc:/qml/NavoSmart/icons/undo.svg";fillMode:Image.PreserveAspectFit } }onClicked:root.undoAreaPoint() }
        DrawingTool { caption:"Anulează desen";padding:2;ToolTip.text:"Șterge desenul Area Scan";contentItem:Item { Image { anchors.centerIn:parent;width:24;height:24;opacity:parent.parent.enabled ? 1 : 0.45;source:"qrc:/qml/NavoSmart/icons/delete.svg";fillMode:Image.PreserveAspectFit } }onClicked:root.clearAreaDrawing() }
        Rectangle {
            visible: root.areaDrawMode==="rectangle" && root.areaDraftPoints.length===2
            width:112;height:48;radius:8;color:"#d9071827";border.color:"#21b7ff"
            Label { anchors.centerIn:parent;text:root.rectangleDimensionsText();color:"white";font.bold:true;font.pixelSize:12 }
        }
    }
    // The narrow edge strips accept touch and hover; the central map remains
    // untouched and can still pan/zoom normally.
    MouseArea {
        id: mapLeftEdge
        objectName: "mapLeftEdgeReveal"
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: 28
        z: 199
        hoverEnabled: true
        onEntered: root.revealMapLeftControls()
        onPressed: root.revealMapLeftControls()
        onPositionChanged: root.revealMapLeftControls()
    }
    MouseArea {
        id: mapRightEdge
        objectName: "mapRightEdgeReveal"
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: 28
        z: 199
        hoverEnabled: true
        onEntered: root.revealMapRightControls()
        onPressed: root.revealMapRightControls()
        onPositionChanged: root.revealMapRightControls()
    }
    Column {
        id: mapControls
        objectName: "mapLeftFloatingTools"
        visible: root.mapLeftControlsVisible
        anchors.left:parent.left; anchors.top:parent.top; anchors.margins:10
        spacing:5; z:200
        HoverHandler {
            id: mapLeftButtonsHover
            onHoveredChanged: if (hovered) root.revealMapLeftControls()
        }
        property int controlSize:44
        component MapTool: HelpTool {
            Accessible.name: ToolTip.text
            property url iconSource: ""
            width:44;height:44;padding:0
            font.pixelSize:22;font.bold:true
            background:Rectangle { radius:8;color:parent.checked||parent.down?"#b0164963":"#800d1722";border.color:parent.checked?"#21b7ff":"#8027394b";border.width:1 }
            contentItem:Image { anchors.centerIn:parent;width:23;height:23;source:parent.iconSource;fillMode:Image.PreserveAspectFit }
        }
        MapTool { objectName:"mapCenterOperator"; text:"TEL"; iconSource:"qrc:/qml/NavoSmart/icons/boat.svg"; Accessible.name:"Centrează pe GPS-ul telefonului";  ToolTip.text:root.operatorLocationValid ? "Centrează harta pe poziția telefonului" : "GPS telefon indisponibil • verifică permisiunea de localizare"; enabled:!root.recordedReplay && root.operatorLocationValid; onClicked:root.centerOnOperator() }
        MapTool { text:"+"; iconSource:"qrc:/qml/NavoSmart/icons/zoom-in.svg";ToolTip.text:"Mărește harta";onClicked:{root.autoFollowBoat=false;liveMap.zoomLevel=liveMap.zoomLevel+1} }
        MapTool { text:"-"; iconSource:"qrc:/qml/NavoSmart/icons/zoom-out.svg";ToolTip.text:"Micșorează harta";onClicked:{root.autoFollowBoat=false;liveMap.zoomLevel=liveMap.zoomLevel-1} }
        MapTool { checkable:true;checked:layersPopup.visible;Accessible.name:"Straturi hartă"; iconSource:"qrc:/qml/NavoSmart/icons/layers.svg";  ToolTip.text:"Straturi hartă"; onClicked:layersPopup.open() }
        MapTool { objectName:"mapFitMission";text:"CTR"; iconSource:root.canFitMission ? "qrc:/qml/NavoSmart/icons/route.svg" : "qrc:/qml/NavoSmart/icons/center.svg";font.pixelSize:10;Accessible.name:root.canFitMission ? "Încadrează întregul traseu" : "Resetează vederea hărții";ToolTip.text:Accessible.name;onClicked:root.canFitMission ? root.fitMission() : root.resetView() }
    }
    Column {
        id: rightMapControls
        objectName: "mapRightFloatingTools"
        visible: root.mapRightControlsVisible
        anchors.right:parent.right; anchors.top:parent.top; anchors.rightMargin:10; anchors.topMargin:10; spacing:5; z:200
        HoverHandler {
            id: mapRightButtonsHover
            onHoveredChanged: if (hovered) root.revealMapRightControls()
        }
        property int controlSize:44
        component RightTool: HelpTool {
            Accessible.name: ToolTip.text
            property url iconSource: ""
            width:44;height:44;padding:0;font.pixelSize:18;font.bold:true
            background: Rectangle {
                radius: 8
                color: parent.checked ? "#c0185366" : parent.down ? "#ac164963" : "#800d1722"
                border.color: parent.checked ? "#35def2" : "#8027394b"
                border.width: parent.checked ? 2 : 1
            }
            contentItem:Image { anchors.centerIn:parent;width:23;height:23;source:parent.iconSource;fillMode:Image.PreserveAspectFit }
        }
        RightTool { text:"MAP"; iconSource:"qrc:/qml/NavoSmart/icons/map.svg";font.pixelSize:11;checkable:true;checked:root.bathymetryHDEnabled;ToolTip.text:root.bathymetryHDEnabled?"Ascunde batimetria HD":"Afișează batimetria HD";onClicked:root.toggleMapLayer() }
        RightTool {
            objectName: "mapNorthHeading"
            text: "N"
            iconSource: "qrc:/qml/NavoSmart/icons/north.svg"
            checkable: true
            checked: root.headingUp

            ToolTip.text: root.headingUp ? "Direcția bărcii sus • apasă pentru Nord sus" : "Nord sus • apasă pentru direcția bărcii sus"
            onClicked: root.headingUp = !root.headingUp
            contentItem: Image {
                anchors.centerIn: parent
                width: 32
                height: 32
                source: "qrc:/qml/NavoSmart/icons/north.svg"
                fillMode: Image.PreserveAspectFit
            }
        }
        RightTool { text:"RUL"; iconSource:"qrc:/qml/NavoSmart/icons/ruler.svg";font.pixelSize:11;checkable:true;checked:root.rulerMode;ToolTip.text:root.rulerMode?root.rulerDistanceText():"Măsoară distanța între două puncte";onClicked:root.toggleRuler() }
        RightTool { text:root.maximized?"MIN":"MAX"; iconSource:"qrc:/qml/NavoSmart/icons/fullscreen.svg";font.pixelSize:10;ToolTip.text:root.maximized?"Revino la dashboard":"Hartă pe tot ecranul";onClicked:root.maximizeRequested() }
    }
    Popup {
        id:layersPopup; parent:Overlay.overlay; anchors.centerIn:parent
        width:Math.min(340,parent ? parent.width-24 : 340); modal:true; focus:true; padding:16; closePolicy:Popup.CloseOnEscape|Popup.CloseOnPressOutside
        background:Rectangle{color:"#0b1c2e";radius:8;border.color:"#21b7ff";border.width:2}
        contentItem:ColumnLayout {
            spacing:8
            Label{text:"STRATURI HARTĂ";color:"white";font.bold:true}
            CheckBox{text:"Traseu parcurs / replay";palette.windowText:"#e9f2fa";checked:layerSettings.trackVisible;onToggled:layerSettings.trackVisible=checked}
            CheckBox{text:"Traseu planificat / Area Scan";palette.windowText:"white";checked:layerSettings.plannedVisible;onToggled:layerSettings.plannedVisible=checked}
            CheckBox{text:"Marcaje sonar";palette.windowText:"white";checked:layerSettings.fishVisible;onToggled:layerSettings.fishVisible=checked}
            CheckBox{text:"Batimetrie HD";palette.windowText:"#e9f2fa";checked:root.bathymetryHDEnabled;onToggled:root.bathymetryHDEnabled=checked}
            CheckBox {
                objectName: "nativeIsobathsToggle"
                text: "Curbe de nivel Kogger (experimental)"
                palette.windowText: "#e9f2fa"
                enabled: root.nativeIsobathsAvailable
                checked: root.nativeIsobathsEnabled
                onToggled: if(root.nativeIsobathsAvailable)root.nativeSurfaceBridge.setIsobathsEnabled(checked)
            }
            RowLayout {
                Layout.fillWidth: true
                enabled: root.nativeIsobathsAvailable && root.nativeIsobathsEnabled
                Label { text:"Pas curbe:";color:"#e9f2fa";font.pixelSize:12 }
                ComboBox {
                    id: isobathsStep
                    objectName: "nativeIsobathsStep"
                    Layout.fillWidth: true
                    model: ["0.5 m","1 m","2 m","5 m"]
                    currentIndex: !root.nativeSurfaceBridge ? 1 :
                        (root.nativeSurfaceBridge.isobathsStepMeters===0.5 ? 0 :
                         root.nativeSurfaceBridge.isobathsStepMeters===2 ? 2 :
                         root.nativeSurfaceBridge.isobathsStepMeters===5 ? 3 : 1)
                    onActivated: function(index) {
                        if(root.nativeIsobathsAvailable)
                            root.nativeSurfaceBridge.setIsobathsStepMeters([0.5,1,2,5][index])
                    }
                }
            }
            Label {
                visible: root.nativeIsobathsEnabled
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                color: "#9db2c5"
                font.pixelSize: 10
                text: "Doar pe batimetria nativă live, cu GPS valid. Nu influențează navigația."
            }
            Button{text:"Salvează zona offline";onClicked:{var region=root.offlineRegion();layersPopup.close();root.offlineMapsRequested(region)}}
            Button{text:"Închide";onClicked:layersPopup.close()}
        }
    }
    Rectangle {
        visible: root.showStatusHint
        anchors.left: mapControls.right; anchors.top: parent.top
        anchors.leftMargin: 8; anchors.topMargin: 10
        width: Math.max(70, Math.min(parent.width - mapControls.width - 180, mapHint.implicitWidth + 18))
        height: 30; radius: 7; color: "#d9101c29"
        Label {
            id: mapHint; anchors.centerIn: parent
            text: root.areaDrawMode === "rectangle" ? (root.areaDraftPoints.length<2 ? "Atinge două colțuri pe hartă" : "Ajustează colțurile • apoi GATA") :
                  root.areaDrawMode === "polygon" ? "Atinge punctele, apoi TERMINĂ" :
                  (root.rulerMode ? "RUL • "+root.rulerDistanceText() :
                   (root.vehicle && root.vehicle.coordinate && root.vehicle.coordinate.isValid ?
                    "Traseu: " + actualTrack.trackPointCount + " • " +
                    (root.areaScanController ? root.areaScanController.laneCount() : 0) + " culoare" :
                    (root.operatorLocationValid ? "GPS TELEFON: OK • BARCA: AȘTEPTARE" : "GPS TELEFON: AȘTEPTARE • verifică permisiunea de locație")))
            color: "white"; font.pixelSize: 11; elide: Text.ElideRight
            width: parent.width - 14
        }
    }

    function adjustZoom(direction) {
        var step = direction > 0 ? 1 : -1
        liveMap.zoomLevel = Math.max(2, Math.min(22, liveMap.zoomLevel + step))
    }

    function centerOnBoatOnce() {
        if(replayPreview) { followReplay(); return }
        if(initialCenterApplied)return
        if(vehicle && vehicle.coordinate && vehicle.coordinate.isValid) {
            liveMap.center=vehicle.coordinate
            liveMap.zoomLevel=Math.max(liveMap.zoomLevel,lakeZoomLevel)
            initialCenterApplied=true
        }
    }
    // Center on the phone when no boat GPS is available; never use it for RTL.
    function centerOnOperator() {
        if(recordedReplay || !operatorLocationValid)return false
        autoFollowBoat=false
        initialCenterApplied=true
        liveMap.center=operatorCoordinate
        liveMap.zoomLevel=Math.max(liveMap.zoomLevel,lakeZoomLevel)
        return true
    }
    function centerOnOperatorOnce() {
        if(replayPreview || initialCenterApplied || !operatorLocationEnabled || !operatorLocationValid)return
        if(vehicle && vehicle.coordinate && vehicle.coordinate.isValid)return
        liveMap.center=operatorCoordinate
        liveMap.zoomLevel=Math.max(liveMap.zoomLevel,lakeZoomLevel)
        initialCenterApplied=true
    }
    onOperatorCoordinateChanged: Qt.callLater(centerOnOperatorOnce)
    Component.onCompleted: { updateVisualPosition(); centerOnBoatOnce(); Qt.callLater(centerOnOperatorOnce) }
    onOperatorLocationValidChanged: if(operatorLocationValid)centerOnOperatorOnce()
    onVehicleChanged: { resetVisualPosition(); initialCenterApplied=false; centerOnBoatOnce() }

    Connections {
        target: root.vehicle
        function onCoordinateChanged() { root.centerOnBoatOnce(); root.adjustBoatFraming() }
    }
    Connections {
        target: QGroundControl.multiVehicleManager
        function onActiveVehicleChanged(activeVehicle) {
            if (activeVehicle && !root.replayPreview) {
                if (activeVehicle.coordinate && activeVehicle.coordinate.isValid) {
                    liveMap.center = activeVehicle.coordinate
                    liveMap.zoomLevel = Math.max(liveMap.zoomLevel, root.lakeZoomLevel)
                    root.initialCenterApplied = true
                }
            }
        }
    }
}

