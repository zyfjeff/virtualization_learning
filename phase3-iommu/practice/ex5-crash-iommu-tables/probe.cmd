gdb set $drhd = (struct dmar_drhd_unit *)((char *)dmar_drhd_units.next - (unsigned long)&((struct dmar_drhd_unit *)0)->list)
p $drhd->iommu->agaw
p $drhd->iommu->msagaw
p $drhd->iommu->root_entry
p/x $drhd->iommu->root_entry[0x4b].lo
gdb set $ctxp = $drhd->iommu->root_entry[0x4b].lo & 0xfffffffffffff000
gdb set $ctx = (struct context_entry *)($ctxp + page_offset_base)
p/x $ctx[0].lo
p/x $ctx[0].hi
