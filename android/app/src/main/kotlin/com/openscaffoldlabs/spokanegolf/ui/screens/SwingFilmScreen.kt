package com.openscaffoldlabs.spokanegolf.ui.screens

import android.Manifest
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openscaffoldlabs.spokanegolf.core.swing.*
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
import com.openscaffoldlabs.spokanegolf.swing.*
import com.openscaffoldlabs.spokanegolf.ui.components.LocalFoldLayout
import com.openscaffoldlabs.spokanegolf.ui.components.rememberPermission
import com.openscaffoldlabs.spokanegolf.ui.layout.FoldLayoutRules
import java.text.DateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.*

private val ash = Color(0xFFB8C7C1)
private fun Double.number(n: Int=2) = String.format(Locale.getDefault(), "%.${n}f", this)

@Composable
fun SwingFilmScreen(viewModel: AppViewModel, onExit: () -> Unit) {
    val c = viewModel.swingCoach
    val ctx = LocalContext.current
    var camera by rememberSaveable { mutableStateOf(false) }
    val permission = rememberPermission(Manifest.permission.CAMERA)
    val book = LocalFoldLayout.current as? FoldLayoutRules.Layout.TwoPane
    LaunchedEffect(Unit) { c.attachStore(ctx) }
    fun open(uri: Uri?) {
        if (uri == null || viewModel.state.value.settings.competitionMode) return
        runCatching { ctx.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
        c.startImport(viewModel.scope,ctx,uri)
    }
    val photos = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { open(it) }
    val files = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { open(it) }
    if (camera) {
        BackHandler { camera=false }
        Box(Modifier.fillMaxSize().background(blackboard), contentAlignment=Alignment.CenterStart) {
            val area = if (book != null) Modifier.width(book.leftWidthDp.dp).fillMaxHeight() else Modifier.fillMaxSize()
            if (permission.granted) SwingCameraPanel(onRecorded={ uri,file ->
                camera=false
                if (viewModel.state.value.settings.competitionMode) file.delete()
                else c.startImport(viewModel.scope,ctx,uri,temporary=file)
            },onClose={camera=false}, modifier=Modifier.fillMaxSize())
            else Column(area.padding(24.dp),verticalArrangement=Arrangement.Center) {
                Copy("Allow the camera for silent recording. You can import a video without camera access.")
                Action(if(permission.denied) "Open settings" else "Allow camera",highlight=true) {
                    if(permission.denied) permission.openAppSettings() else permission.request()
                }
                Action("Cancel") { camera=false }
            }
        }
        return
    }
    if (c.isAnalyzing) {
        BackHandler { c.cancelImport() }
        Box(Modifier.fillMaxSize().background(blackboard)) {
            Column(if(book!=null) Modifier.width(book.leftWidthDp.dp).fillMaxHeight() else Modifier.fillMaxSize(),
                horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.Center) {
                CircularProgressIndicator(color=citron)
                Spacer(Modifier.height(22.dp))
                Copy("Finding the swing…",22)
                Copy("Processing on this phone",14,ash)
                Action("Cancel") { c.cancelImport() }
            }
        }
        return
    }
    val example = !c.reviewing
    key(example,c.currentEntry?.id,c.videoUri,c.reviewOnly) {
        val film = remember {
            when {
                example -> SwingFilm.illustration(ctx.assets.open("swing_motion.txt").bufferedReader().use { it.readText() })
                c.reviewOnly -> SwingFilm.tracked(SwingCapture(emptyList(),1.0,false),null)
                else -> SwingFilm.tracked(c.capture,c.report)
            }
        }
        val p = remember { Projector(film, example, if(example) null else c.videoUri, c.filmPosition) }
        BindFilm(p)
        fun save() { c.filmPosition=p.at; p.stop() }
        fun exit() { save(); onExit() }
        fun record() { save(); camera=true; if(!permission.granted && !permission.denied) permission.request() }
        fun pick() { p.stop(); photos.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.VideoOnly)) }
        fun browse() { p.stop(); files.launch(arrayOf("video/*")) }
        fun trim() {
            c.videoUri?.let { c.startImport(viewModel.scope,ctx,Uri.parse(it),selection=p.trimA..(p.trimB ?: p.duration)) }
        }
        BackHandler {
            when {
                p.drawing -> {p.drawing=false; p.controls=true}
                p.page != null -> p.show(null)
                !p.controls -> p.controls=true
                else -> exit()
            }
        }
        val reading = if (example) null else c.study
        val prior = if (example) null else c.permittedPath
        val top: @Composable () -> Unit = { FilmTop(p,::exit,::record,::pick) }
        val actions: @Composable () -> Unit = { Transport(p,c) }
        val tray: @Composable (FilmPage) -> Unit = { panel ->
            Panel(panel,p,c,reading,::browse,::trim,::record)
        }
        val stage: @Composable (Modifier) -> Unit = { bounds ->
            FilmStage(p,reading?.roll ?: 0.0,prior,bounds)
        }
        val latest by rememberUpdatedState(stage)
        val filmView = remember { movableContentOf<Modifier> { area -> latest(area) } }
        BoxWithConstraints(Modifier.fillMaxSize().background(blackboard).testTag("film.root")) {
            val deck = book != null && (book.alignedToHinge || maxHeight >= 540.dp)
            val wide = maxWidth > maxHeight
            val notice = p.problem ?: c.errorMessage
            if (deck) {
                Row(Modifier.fillMaxSize()) {
                    filmView(Modifier.width(book.leftWidthDp.dp).fillMaxHeight())
                    Spacer(Modifier.width(book.gutterWidthDp.dp))
                    Column(Modifier.weight(1f).fillMaxHeight().testTag("film.deck")) {
                        top()
                        if (notice != null) Copy(notice,14,ice)
                        Box(Modifier.weight(1f).fillMaxWidth()) {
                            if (p.controls) tray(p.page ?: FilmPage.COACH)
                            else Box(Modifier.fillMaxSize().clickable { p.controls=true },contentAlignment=Alignment.Center) {
                                Copy("Show tools",16,citron)
                            }
                        }
                        actions()
                    }
                }
            } else {
                filmView(Modifier.fillMaxSize())
                if (p.controls) {
                    Box(Modifier.fillMaxWidth().align(Alignment.TopCenter)
                        .background(Brush.verticalGradient(listOf(Color.Black.copy(.72f),Color.Transparent))).padding(bottom=12.dp)) {
                        top()
                    }
                    Column(Modifier.fillMaxWidth().align(Alignment.BottomCenter)
                        .background(Brush.verticalGradient(listOf(Color.Transparent,Color.Black.copy(.90f))))
                        .padding(top=if(wide) 4.dp else 24.dp),horizontalAlignment=Alignment.CenterHorizontally) {
                        if (notice != null) Copy(notice,13,Color.White)
                        if (wide) Shuttle(p,c,true) else actions()
                    }
                    p.page?.let { screen ->
                        Box(Modifier.fillMaxSize().background(Color.Black.copy(.26f)).clickable { p.show(null) })
                        val place = if (wide) Modifier.align(Alignment.CenterEnd).fillMaxHeight().widthIn(max=360.dp).fillMaxWidth(.48f)
                                    else Modifier.align(Alignment.BottomCenter).fillMaxWidth().fillMaxHeight(.54f)
                        Box(place.clip(RoundedCornerShape(topStart=20.dp,topEnd=if(wide) 0.dp else 20.dp))
                            .background(blackboard).pointerInput(Unit) { detectTapGestures { } }) { tray(screen) }
                    }
                }
            }
            if (p.drawing) Text("Drag to draw · Tap to exit",color=citron,modifier=Modifier.align(Alignment.TopStart).padding(18.dp).background(blackboard).padding(6.dp))
        }
    }
}

@Composable private fun FilmTop(p:Projector, exit:()->Unit,record:()->Unit,pick:()->Unit) {
    Row(Modifier.fillMaxWidth().padding(horizontal=10.dp,vertical=6.dp),verticalAlignment=Alignment.CenterVertically) {
        Action("×","film.exit",desc="Close swing",size=30,run=exit)
        Column(Modifier.weight(1f)) {
            Copy("Swing",20,Color.White,true)
            Copy(if(p.example) "EXAMPLE" else if(p.noMovie) "POSE REPLAY" else "REPLAY",10,citron,true)
        }
        val tight = p.zoom > 1.01f
        Box(Modifier.size(48.dp).clip(CircleShape).testTag("film.frame")
            .clickable(role=Role.Button) { p.closeUp() }
            .semantics { contentDescription = if (tight) "Fit full frame" else "Frame golfer" },
            contentAlignment = Alignment.Center) {
            Canvas(Modifier.size(21.dp)) {
                val color = if (tight) citron else Color.White
                val stroke = 1.8.dp.toPx()
                for (x in listOf(0f,1f)) for (y in listOf(0f,1f)) {
                    val pt = Offset(x*size.width,y*size.height)
                    drawLine(color,pt,pt+Offset((1-2*x)*size.width*.29f,0f),stroke,StrokeCap.Round)
                    drawLine(color,pt,pt+Offset(0f,(1-2*y)*size.height*.29f),stroke,StrokeCap.Round)
                }
                if (!tight) drawCircle(color,2.2.dp.toPx(),center)
            }
        }
        Action("Record","studio.record",dot=true,run=record)
        Action("Import","studio.import",highlight=true,run=pick)
    }
}

@Composable private fun Transport(p: Projector,c:SwingCoachModel) {
    Column(Modifier.fillMaxWidth().testTag("film.transport").padding(horizontal=12.dp)) {
        Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceEvenly) {
            if (p.film.marks.size == 4) SwingFilm.labels.forEachIndexed { index,label ->
                Action(label,"film.phase.$index",selected=p.film.phase(p.at)==index,size=13) {
                    p.seek(p.film.marks[index]); c.select(SwingKeyframePhase.entries[index])
                }
            } else Copy("Manual review · Choose a range in Tools",13,ash)
        }
        Ruler(p)
        Shuttle(p,c,false)
    }
}

@Composable private fun Ruler(p:Projector) {
    val window = p.bounds
    val span = window.endInclusive-window.start
    Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically) {
        Text("${p.at.number()}s",color=Color.White,fontFamily=FontFamily.Monospace,fontSize=12.sp)
        Canvas(Modifier.padding(horizontal=10.dp).weight(1f).height(48.dp).testTag("film.ruler")
            .semantics {
                contentDescription="Scrub swing"
                progressBarRangeInfo=ProgressBarRangeInfo(p.at.toFloat(),window.start.toFloat()..window.endInclusive.toFloat())
                setProgress { p.seek(it.toDouble()); true }
            }
            .pointerInput(window) { detectTapGestures { p.seek(window.start+span*it.x/size.width.coerceAtLeast(1)) } }
            .pointerInput(window) { detectDragGestures { move,_ ->
                move.consume();p.seek(window.start+span*move.position.x/size.width.coerceAtLeast(1))
            } }) {
            val y=size.height/2
            fun x(t:Double)=size.width*((t-window.start)/span).coerceIn(0.0,1.0).toFloat()
            for (i in 0..58) {
                val a=size.width*i/58
                val h=(if(i%5==0) 8.dp else 4.dp).toPx()
                drawLine(if(a<=x(p.at)) citron else Color.White.copy(.45f),Offset(a,y-h),Offset(a,y+h),1.4.dp.toPx())
            }
            for(m in p.film.marks) drawCircle(Color.White,2.dp.toPx(),Offset(x(m),y+12.dp.toPx()))
            drawLine(Color.White, Offset(x(p.at),y-15.dp.toPx()),Offset(x(p.at),y+15.dp.toPx()),3.dp.toPx(),StrokeCap.Round)
        }
        Action("${p.rate}×","film.speed",desc="Playback speed ${p.rate} times",size=13) { p.speed() }
    }
}

@Composable private fun Shuttle(p: Projector,c: SwingCoachModel,wide:Boolean) {
    Row(Modifier.fillMaxWidth().padding(bottom=7.dp).horizontalScroll(rememberScrollState()),
        horizontalArrangement=Arrangement.spacedBy(4.dp,Alignment.CenterHorizontally),verticalAlignment=Alignment.CenterVertically) {
        Action("Tools","film.tools",selected=p.page==FilmPage.TOOLS,size=14) {p.show(FilmPage.TOOLS)}
        if (wide) Action("Saved","film.saved",size=14){p.show(FilmPage.LIBRARY)}
        Action("‹","film.previous",desc="Previous pose",size=30) {p.seek(p.film.step(p.at,false,p.bounds))}
        Box(Modifier.size(56.dp).clip(CircleShape).background(citron).testTag("film.play")
            .clickable { p.play() }.semantics { contentDescription=if(p.playing) "Pause swing" else "Play swing" },
            contentAlignment=Alignment.Center) {
            Canvas(Modifier.size(24.dp)) {
                val w=size.width
                if (p.playing) for (x in listOf(.32f,.68f)) drawLine(blackboard,Offset(x*w,.11f*w),Offset(x*w,.89f*w),.19f*w)
                else drawPath(Path().apply { moveTo(.24f*w,.07f*w);lineTo(.93f*w,w*.5f);lineTo(.24f*w,.93f*w);close() },blackboard)
            }
        }
        Action("›","film.next",desc="Next pose",size=30) {p.seek(p.film.step(p.at,true,p.bounds))}
        if(wide) {
            Column(Modifier.width(196.dp)) { Ruler(p) }
            Action("Top","film.phase.1") { p.film.marks.getOrNull(1)?.let{p.seek(it);c.select(SwingKeyframePhase.TOP)} }
        }
        Action("Coach","film.coach",selected=p.page==FilmPage.COACH,size=14) { p.show(FilmPage.COACH) }
        if(!wide) Action("Saved","film.saved",size=14){p.show(FilmPage.LIBRARY)}
    }
}

@Composable private fun Action(text:String, tag:String="", selected:Boolean=false,highlight:Boolean=false,
    dot:Boolean=false,desc:String?=null,size:Int=15,run:()->Unit) {
    Row(Modifier.then(if(tag.isEmpty()) Modifier else Modifier.testTag(tag)).heightIn(min=48.dp).widthIn(min=48.dp)
        .clip(RoundedCornerShape(30.dp)).background(if(highlight) citron else Color.Transparent)
        .clickable(role=Role.Button,onClick=run).semantics { if(desc!=null) contentDescription=desc;this.selected=selected }
        .padding(horizontal=if(highlight) 15.dp else 7.dp),horizontalArrangement=Arrangement.Center,verticalAlignment=Alignment.CenterVertically) {
        if(dot) {Box(Modifier.size(9.dp).background(Color(0xFFFF795C),CircleShape));Spacer(Modifier.width(5.dp))}
        Text(text,fontWeight=FontWeight.SemiBold,color=if(highlight) blackboard else if(selected) citron else Color.White,
            fontSize=size.sp,maxLines=1)
    }
}
@Composable private fun Copy(s:String,n:Int=16,color:Color=Color.White,bold:Boolean=false) {
    Text(s,fontSize=n.sp,lineHeight=(n*1.29).sp,color=color,fontWeight=if(bold) FontWeight.SemiBold else FontWeight.Normal)
}

@Composable private fun Panel(panel:FilmPage,p:Projector,c:SwingCoachModel,reading:SwingStudy?,browse:()->Unit,trim:()->Unit,record:()->Unit) {
    Column(Modifier.fillMaxSize().background(blackboard).padding(horizontal=18.dp).testTag("film.panel")) {
        Row(verticalAlignment=Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) { Copy(when(panel){
                FilmPage.TOOLS -> "Video tools"; FilmPage.COACH -> "Swing notes"
                FilmPage.TRIM -> "Select a swing"; FilmPage.LIBRARY -> "Saved swings"
            },20,Color.White,true) }
            if (p.page!=null) Action("Done","film.done",selected=true) {p.show(null)}
        }
        key(panel) {
            Column(Modifier.fillMaxWidth().weight(1f).verticalScroll(rememberScrollState()).padding(vertical=10.dp),
                verticalArrangement=Arrangement.spacedBy(10.dp)) {
                when(panel) {
                    FilmPage.TOOLS -> {
                        Copy("Tap the frame icon or double-tap the film for a close-up. Pinch to zoom and drag to pan. At full view, swipe to scrub. Tap once to hide controls.",14,ash)
                        FlowLine {
                            Action(if(p.zoom>1f) "Fit frame" else "Zoom in","film.zoom",highlight=true){p.closeUp();p.show(null)}
                            Action(if(p.loop) "Loop on" else "Loop off",selected=p.loop){p.loop=!p.loop}
                            if(p.film.marks.isNotEmpty()) Action(if(p.whole) "Entire clip" else "One swing",selected=p.whole) {
                                p.whole=!p.whole;p.seek(p.at)
                            }
                        }
                        if(p.film.times.isNotEmpty()) FlowLine {
                            for ((type,name) in listOf(Ink.NONE to "Clean",Ink.TRACE to "Path",Ink.BODY to "Body",Ink.SETUP to "Address")) {
                                Action(name,"film.ink.${type.name}",selected=p.ink==type) {p.ink=type;p.show(null)}
                            }
                        }
                        FlowLine {
                            Action("Draw line","film.line"){p.show(null);p.drawing=true;p.controls=false}
                            if (p.guide!=null) Action("Clear line") { p.guide=null }
                            if (reading?.roll!=null) Action(if(p.leveled)"Leveled" else "Original",selected=p.leveled) { p.leveled=!p.leveled }
                        }
                        if (c.canTrim) Action("Find another swing","film.trim",highlight=true){p.show(FilmPage.TRIM)}
                        Action("Browse files","studio.files",run=browse)
                        if(!p.example) Action("Close clip and show example"){c.showSample()}
                        Copy("Video stays on this phone. Temporary recordings are removed when you switch clips.",13,ash)
                    }
                    FilmPage.COACH -> Notes(p,c,reading,record)
                    FilmPage.LIBRARY -> Saved(p,c,browse)
                    FilmPage.TRIM -> {
                        Copy("Drag the time ruler. Set a start and end around one swing.",14,ash)
                        Ruler(p)
                        FlowLine {
                            Action("Start ${p.trimA.number()}s") { p.trimA=p.at }
                            Action("End ${(p.trimB ?: p.duration).number()}s") { p.trimB=p.at }
                        }
                        if ((p.trimB ?: p.duration)-p.trimA>=.4) Action("Analyze selection",highlight=true,run=trim)
                        else Copy("Choose at least 0.4 seconds.",14,citron)
                        Action("Reset range") { p.trimA=0.0; p.trimB=null }
                    }
                }
            }
        }
    }
}

@Composable private fun FlowLine(content:@Composable RowScope.()->Unit) {
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),verticalAlignment=Alignment.CenterVertically,
        horizontalArrangement=Arrangement.spacedBy(4.dp),content=content)
}

@Composable private fun Notes(p:Projector,c:SwingCoachModel,r:SwingStudy?,record:()->Unit) {
    if(p.example){
        Copy("FACE ON    /    ILLUSTRATION",12,citron,true)
        Copy("Watch the change of direction",22,Color.White,true)
        Copy("Start at the top and step forward to see the hands return. Import or record your swing for personal feedback.",15,ash)
        Action("Trace the hands",highlight=true){p.ink=Ink.TRACE;p.seek(p.film.marks[1]);p.show(null)}
    } else if(r==null) {
        Copy("Tracking was incomplete. Review the full video, draw a line or isolate a shorter section.")
        if (c.canTrim) Action("Select a swing",highlight=true){p.show(FilmPage.TRIM)}
    } else {
        Copy(r.viewLabel.uppercase(),12,citron,true)
        Copy(r.focus.title,21,Color.White,true)
        Copy(r.focus.evidence,15,ash)
        r.rhythm?.let { Copy("${it.number(1)} to 1  ·  back / return",17,citron,true) }
        r.backswing?.let { Copy("Back ${it.number()}s     Return ${r.downswing?.number()}s",14) }
        r.trunkDegrees?.let { Copy("Torso at address   ${it.roundToInt()}° in this view") }
        r.elbowDegrees?.let { Copy("Lead elbow at top   ${it.roundToInt()}° in this view") }
        if(!r.canCompare) Copy("Movement or perspective limits the measurements. Compare timing first.",14,ash)
        if (p.film.marks.size==4) Action("Inspect the top",highlight=true){p.seek(p.film.marks[1]);p.ink=Ink.BODY;p.show(null)}
        Copy(r.focus.drill,16)
        if(r.complete) FlowLine {
            Action(if(c.practiceCount==3)"Reset reps" else "Log rep ${c.practiceCount+1} / 3","film.rep"){c.practiceCount=(c.practiceCount+1)%4}
            Action("Record again",run=record)
        }
        Copy("Return follows the hands near their low point. Ball contact is unverified. Times follow the source video.",13,ash)
        FlowLine {
            for ((choice,label) in listOf(null to "Auto", SwingCameraView.DOWN_THE_LINE to "Down line",SwingCameraView.FACE_ON to "Face on"))
                Action(label,selected=c.cameraViewChoice==choice){ c.setCameraView(choice) }
        }
        Action(if(c.leftHanded)"Left-handed" else "Right-handed"){ c.leftHanded=!c.leftHanded }
        r.roll?.let { Copy("Estimated camera tilt   ${it.number(1)}°",14,ash) }
    }
    Copy("On this phone only",13,ash)
}
@Composable private fun Saved(p:Projector,c:SwingCoachModel,browse:()->Unit) {
    var deleting by remember { mutableStateOf<String?>(null) }
    Action("Browse files","studio.files",run=browse)
    if (c.history.isEmpty()) Copy("Record or import a swing to start your library.",16,ash)
    if (c.comparedEntry!=null) {
        if(c.permittedPath==null) Copy("These views differ. The earlier hand path is hidden.",14,ice)
        else Copy("Earlier path in blue, current path in lime. Both start at address.",14,ice)
        c.referenceStudy?.rhythm?.let { Copy("Earlier rhythm   ${it.number(1)} to 1") }
        Action("Clear comparison"){c.clearComparison()}
    }
    val date=remember{DateFormat.getDateTimeInstance(DateFormat.MEDIUM,DateFormat.SHORT)}
    for (row in c.history) {
        Box(Modifier.fillMaxWidth().height(1.dp).background(Color.White.copy(.15f)))
        val active=c.currentEntry?.id==row.id
        Action(date.format(Date(row.savedAtEpochMs)),selected=active){
            if(!active)c.openEntry(row.id)
            p.show(null)
        }
        FlowLine {
            if (!active && !p.example && !c.reviewOnly) Action("Compare") {
                c.compareEntry(row.id)
                if (c.permittedPath!=null) p.show(null)
            }
            if (deleting==row.id) {
                Action("Confirm delete"){c.deleteEntry(row.id);deleting=null}
                Action("Cancel"){deleting=null}
            } else Action("Delete"){deleting=row.id}
        }
    }
    Copy("History saves motion data. Temporary recordings are removed when you switch clips. Original files are untouched.",13,ash)
}
