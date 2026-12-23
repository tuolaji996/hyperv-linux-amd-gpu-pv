# SPDX-License-Identifier: LicenseRef-MITNC-1.0
import gi, math, time
gi.require_version('Gtk','4.0'); gi.require_version('Gdk','4.0'); gi.require_version('Graphene','1.0')
from gi.repository import Gtk, Gdk, Graphene
t0=time.time()
class Anim(Gtk.Widget):
    def do_snapshot(self, snap):
        w=self.get_width(); h=self.get_height(); t=time.time()-t0
        c=Gdk.RGBA(); r=Graphene.Rect()
        for i in range(60):
            c.red=(i*37%255)/255; c.green=(i*91%255)/255; c.blue=(i*53%255)/255; c.alpha=0.8
            x=(math.sin(t*2+i)*0.5+0.5)*(w-300); y=(math.cos(t*1.7+i*0.7)*0.5+0.5)*(h-300)
            r.init(x,y,300,300); snap.append_color(c,r)
def act(app):
    w=Gtk.ApplicationWindow(application=app); a=Anim(); w.set_child(a)
    a.add_tick_callback(lambda *x:(a.queue_draw(),True)[1]); w.set_default_size(700,500); w.present()
app=Gtk.Application(application_id='test.gpu.anim'); app.connect('activate',act); app.run()
