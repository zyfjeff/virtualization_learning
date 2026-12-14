gdb set $vdev = (struct vhost_dev *)((struct file *)@VHOST_NET_FILE@)->private_data
p $vdev->mm
p $vdev->umem
p $vdev->nvqs
p $vdev->vqs
gdb set $vq0 = $vdev->vqs[0]
p $vq0->kick
p $vq0->call_ctx.ctx
p $vq0->num
