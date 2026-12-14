gdb set $df = (struct vfio_device_file *)((struct file *)@VFIO_DEV_FILE@)->private_data
gdb set $vdev = $df->device
p $vdev->kvm
p $vdev->group
gdb set $core = (struct vfio_pci_core_device *)((char *)$vdev - (unsigned long)&((struct vfio_pci_core_device *)0)->vdev)
p $core->pdev
p $core->pdev->devfn
p $core->pdev->bus->number
p $core->msix_size
p $core->msix_offset
gdb set $grp = $vdev->group
p $grp->iommu_group
p $grp->iommu_group->owner_cnt
p $grp->iommu_group->domain
p $grp->iommu_group->default_domain
