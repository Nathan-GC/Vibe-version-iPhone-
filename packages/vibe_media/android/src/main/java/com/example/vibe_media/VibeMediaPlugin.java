package com.example.vibe_media;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.media.MediaCodecInfo;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.util.Size;

import androidx.activity.result.PickVisualMediaRequest;
import androidx.activity.result.contract.ActivityResultContracts;
import androidx.annotation.NonNull;
import androidx.annotation.OptIn;
import androidx.media3.common.Effect;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.effect.Crop;
import androidx.media3.effect.FrameDropEffect;
import androidx.media3.effect.Presentation;
import androidx.media3.transformer.Composition;
import androidx.media3.transformer.DefaultEncoderFactory;
import androidx.media3.transformer.EditedMediaItem;
import androidx.media3.transformer.EditedMediaItemSequence;
import androidx.media3.transformer.Effects;
import androidx.media3.transformer.EncoderUtil;
import androidx.media3.transformer.ExportException;
import androidx.media3.transformer.ExportResult;
import androidx.media3.transformer.InAppMp4Muxer;
import androidx.media3.transformer.ProgressHolder;
import androidx.media3.transformer.Transformer;
import androidx.media3.transformer.VideoEncoderSettings;

import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Set;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;

/**
 * Vidéo de fond de Vibe Player : choix dans la galerie sans copie, puis conversion en un clip léger
 * et muet. Voir lib/vibe_media.dart côté Dart.
 *
 * Media3 Transformer décode, recadre et encode sur la puce vidéo et la carte graphique du
 * téléphone ; il ramène aussi le HDR en SDR, ce que la version de FFmpeg de l'app ne sait pas faire.
 * Tout se passe sur le fil principal, qu'il exige pour ses appels : le travail, lui, est ailleurs.
 */
@OptIn(markerClass = UnstableApi.class)
public class VibeMediaPlugin implements FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler,
        PluginRegistry.ActivityResultListener {

    private static final int PICK_VIDEO = 0x5642;
    private static final long PROGRESS_EVERY_MS = 250;

    private final Handler main = new Handler(Looper.getMainLooper());
    private MethodChannel channel;
    private Context context;
    private ActivityPluginBinding activity;
    private MethodChannel.Result pendingPick;

    // Conversion en cours : les deux vont ensemble.
    private Transformer transformer;
    private MethodChannel.Result pendingExport;

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        channel = new MethodChannel(binding.getBinaryMessenger(), "vibe_media");
        channel.setMethodCallHandler(this);
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
        cancelExport();
        context = null;
    }

    @Override
    public void onAttachedToActivity(@NonNull ActivityPluginBinding binding) {
        activity = binding;
        binding.addActivityResultListener(this);
    }

    @Override
    public void onDetachedFromActivityForConfigChanges() {
        onDetachedFromActivity();
    }

    @Override
    public void onReattachedToActivityForConfigChanges(@NonNull ActivityPluginBinding binding) {
        onAttachedToActivity(binding);
    }

    @Override
    public void onDetachedFromActivity() {
        if (activity != null) activity.removeActivityResultListener(this);
        activity = null;
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        switch (call.method) {
            case "pickVideo":
                pickVideo(result);
                break;
            case "exportVideo":
                exportVideo(call, result);
                break;
            case "cancelExport":
                cancelExport();
                result.success(null);
                break;
            default:
                result.notImplemented();
        }
    }

    private void pickVideo(MethodChannel.Result result) {
        // Second appui avant que la galerie ne s'ouvre.
        if (activity == null || pendingPick != null) {
            result.success(null);
            return;
        }
        Intent gallery = new ActivityResultContracts.PickVisualMedia().createIntent(
                context,
                new PickVisualMediaRequest.Builder()
                        .setMediaType(ActivityResultContracts.PickVisualMedia.VideoOnly.INSTANCE)
                        .build());
        pendingPick = result;
        try {
            activity.getActivity().startActivityForResult(gallery, PICK_VIDEO);
        } catch (ActivityNotFoundException e) {
            pendingPick = null;
            result.error("no_gallery", null, null);
        }
    }

    @Override
    public boolean onActivityResult(int requestCode, int resultCode, Intent data) {
        if (requestCode != PICK_VIDEO) return false;
        final MethodChannel.Result result = pendingPick;
        pendingPick = null;
        if (result != null) {
            Uri video = resultCode == Activity.RESULT_OK && data != null ? data.getData() : null;
            result.success(video == null ? null : video.toString());
        }
        return true;
    }

    private void exportVideo(MethodCall call, MethodChannel.Result result) {
        if (transformer != null) {
            result.error("busy", null, null);
            return;
        }
        MediaItem clip = new MediaItem.Builder()
                .setUri(Uri.parse((String) call.argument("source")))
                .setClippingConfiguration(new MediaItem.ClippingConfiguration.Builder()
                        .setStartPositionMs(number(call, "startMs").longValue())
                        .setEndPositionMs(number(call, "endMs").longValue())
                        .build())
                .build();
        final Size size = supportedSize(number(call, "width").intValue(), number(call, "height").intValue());
        // Les images en trop d'abord : inutile de recadrer celles qu'on jette.
        List<Effect> effects = Arrays.asList(
                FrameDropEffect.createDefaultFrameDropEffect(number(call, "frameRate").floatValue()),
                crop(call),
                Presentation.createForWidthAndHeight(
                        size.getWidth(), size.getHeight(), Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP));
        EditedMediaItem edited = new EditedMediaItem.Builder(clip)
                .setRemoveAudio(true)
                .setEffects(new Effects(Collections.emptyList(), effects))
                .build();
        Composition composition = new Composition.Builder(
                EditedMediaItemSequence.withVideoFrom(Collections.singletonList(edited)))
                // Sans effet sur une vidéo ordinaire. Un fond HDR éblouirait à côté des boutons.
                .setHdrMode(Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL)
                .build();

        final Transformer started = new Transformer.Builder(context)
                .setVideoMimeType(MimeTypes.VIDEO_H264)
                .setEncoderFactory(new DefaultEncoderFactory.Builder(context)
                        .setRequestedVideoEncoderSettings(new VideoEncoderSettings.Builder()
                                .setBitrate(number(call, "bitrate").intValue())
                                .build())
                        .build())
                // Media3 recopie sinon la date, le lieu et l'appareil de la prise de vue. Le sélecteur
                // d'Android masque déjà le lieu, mais tous les téléphones ne l'ont pas.
                .setMuxerFactory(new InAppMp4Muxer.Factory(Set::clear))
                .addListener(new Transformer.Listener() {
                    @Override
                    public void onCompleted(@NonNull Composition done, @NonNull ExportResult exportResult) {
                        final MethodChannel.Result pending = endExport();
                        if (pending != null) pending.success(true);
                    }

                    @Override
                    public void onError(@NonNull Composition failed, @NonNull ExportResult exportResult,
                            @NonNull ExportException error) {
                        final MethodChannel.Result pending = endExport();
                        // Le message de l'erreur peut citer le fichier : le journal n'en a que le type.
                        Throwable cause = error.getCause();
                        if (pending != null) {
                            pending.error(error.getErrorCodeName(),
                                    cause == null ? null : cause.getClass().getSimpleName(), null);
                        }
                    }
                })
                .build();
        started.start(composition, (String) call.argument("output"));
        // Après `start`, qui peut lever une exception : sinon l'app se croirait occupée pour toujours.
        transformer = started;
        pendingExport = result;
        main.postDelayed(this::reportProgress, PROGRESS_EVERY_MS);
    }

    /** De 0 à 1 vers le bas côté Dart ; de -1 à 1 vers le haut pour la carte graphique. */
    private static Crop crop(MethodCall call) {
        return new Crop(
                number(call, "left").floatValue() * 2 - 1,
                number(call, "right").floatValue() * 2 - 1,
                1 - number(call, "bottom").floatValue() * 2,
                1 - number(call, "top").floatValue() * 2);
    }

    /**
     * La taille demandée, ou la plus proche que ce téléphone sait encoder. Media3 la réduirait de
     * lui-même, mais sans rogner : l'arrondi laisserait un trait noir sur un bord de la vidéo.
     */
    private static Size supportedSize(int width, int height) {
        // Une vidéo debout est encodée couchée ; le fichier dit de la redresser.
        final boolean upright = height > width;
        Size best = null;
        for (MediaCodecInfo encoder : EncoderUtil.getSupportedEncoders(MimeTypes.VIDEO_H264)) {
            Size size = EncoderUtil.getSupportedResolution(encoder, MimeTypes.VIDEO_H264,
                    upright ? height : width, upright ? width : height);
            if (size == null) continue;
            if (best == null || size.getWidth() * size.getHeight() > best.getWidth() * best.getHeight()) best = size;
        }
        if (best == null) return new Size(width, height);
        return upright ? new Size(best.getHeight(), best.getWidth()) : best;
    }

    /** Un entier arrive de Dart en Integer ou en Long selon sa taille. */
    private static Number number(MethodCall call, String name) {
        final Number value = call.argument(name);
        return value == null ? 0 : value;
    }

    private void reportProgress() {
        if (transformer == null) return;
        ProgressHolder holder = new ProgressHolder();
        if (transformer.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) {
            channel.invokeMethod("progress", holder.progress);
        }
        main.postDelayed(this::reportProgress, PROGRESS_EVERY_MS);
    }

    private void cancelExport() {
        if (transformer == null) return;
        transformer.cancel();
        final MethodChannel.Result pending = endExport();
        if (pending != null) pending.success(false);
    }

    private MethodChannel.Result endExport() {
        final MethodChannel.Result pending = pendingExport;
        transformer = null;
        pendingExport = null;
        return pending;
    }
}
