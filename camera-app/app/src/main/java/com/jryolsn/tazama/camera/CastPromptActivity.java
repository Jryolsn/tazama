package com.jryolsn.tazama.camera;

import android.app.Activity;
import android.app.NotificationManager;
import android.content.Intent;
import android.media.projection.MediaProjectionConfig;
import android.media.projection.MediaProjectionManager;
import android.os.Build;
import android.os.Bundle;

/**
 * Invisible screen that asks Android for a new cast after the phone was locked. Android stops a cast when the
 * phone locks and needs the user's consent for every new one, so this is one tap on the system dialog.
 */
public class CastPromptActivity extends Activity {
    private static final int REQ_CAST = 1;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        CameraService.promptShown = true;
        getSystemService(NotificationManager.class).cancel(CameraService.RESUME_NOTIFICATION);
        if (savedInstanceState != null) return; // the dialog is already up
        if (!CameraService.running || !CameraService.resumeCastPending) {
            finish();
            return;
        }
        MediaProjectionManager mpm = getSystemService(MediaProjectionManager.class);
        Intent ask = Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE
                ? mpm.createScreenCaptureIntent(MediaProjectionConfig.createConfigForDefaultDisplay())
                : mpm.createScreenCaptureIntent();
        startActivityForResult(ask, REQ_CAST);
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode != REQ_CAST) return;
        Intent service = new Intent(this, CameraService.class);
        if (resultCode == RESULT_OK && data != null) {
            service.setAction(CameraService.ACTION_CAST).putExtra("code", resultCode).putExtra("data", data)
                    .putExtra("wake", true);
        } else {
            service.setAction(CameraService.ACTION_RESUME_DECLINED);
        }
        startService(service);
        finish();
    }
}
